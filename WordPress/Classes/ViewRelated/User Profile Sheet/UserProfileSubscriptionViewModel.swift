import CoreData
import Foundation
import UIKit
import WordPressData
import WordPressKit
import WordPressShared

/// Reads and toggles the account's subscription to a liker's site, backing the
/// Subscribe button in ``UserProfileSheetViewController``.
///
/// Matches the Android implementation of the same feature: the button exists only in
/// the profile sheet (never inline in the likes list), it is absent rather than
/// disabled when there is nothing to subscribe to, and it flips before the request
/// finishes so the tap reads as instant, reverting if the request fails.
@MainActor
final class UserProfileSubscriptionViewModel: ObservableObject {

    /// Drives the button title: "Subscribed" when `true`, "Subscribe" when `false`.
    @Published private(set) var isSubscribed: Bool

    /// `false` while a toggle is in flight. The whole request has to settle before the
    /// next tap: subscribing also caches the followed site, and a second tap before that
    /// finished would toggle from the pre-tap state and so send the wrong direction.
    @Published private(set) var isEnabled = true

    /// The toggle currently in flight, if any. Readable so tests can await it.
    private(set) var toggleTask: Task<Void, Never>?

    private let siteID: Int64
    private let siteURL: String
    private let siteTitle: String
    private let service: UserProfileSubscriptionServiceProtocol

    /// Returns `nil` when there is no WordPress.com site this account can subscribe to,
    /// which leaves the button out instead of showing a dead one. That covers a liker
    /// known only by URL (a self-hosted or non-WordPress.com author has no blog ID), an
    /// account that cannot subscribe, and the account's own profile, which the API rejects.
    init?(
        user: LikeUser,
        service: UserProfileSubscriptionServiceProtocol = UserProfileSubscriptionService()
    ) {
        guard let blog = user.preferredBlog, blog.blogID > 0, !blog.blogUrl.isEmpty else {
            return nil
        }
        // Subscribing is a WordPress.com account action, so it needs an account to act as.
        guard let currentUserID = service.currentUserID else {
            return nil
        }
        // A liker the API gave no user ID for reads as 0. Comparing only assigned ids keeps
        // that unknown from matching and hiding the button on somebody else's profile.
        if user.userID > 0, user.userID == currentUserID {
            return nil
        }

        self.siteID = blog.blogID
        self.siteURL = blog.blogUrl
        // The title names the site in the resulting notice. `blogName` is empty for some
        // likers, where the URL is the only thing left to call the site.
        self.siteTitle = blog.blogName.isEmpty ? blog.blogUrl : blog.blogName
        self.service = service
        self.isSubscribed = service.isSubscribed(toSiteID: blog.blogID)

        observeStoredSubscription(in: user.managedObjectContext)
    }

    /// Subscribes to the site, or unsubscribes when already subscribed.
    func toggleSubscription() {
        guard isEnabled else {
            return
        }

        let isSubscribing = !isSubscribed
        isSubscribed = isSubscribing
        isEnabled = false

        let generator = UINotificationFeedbackGenerator()
        generator.prepare()

        toggleTask = Task { @MainActor in
            var didSucceed = true
            do {
                if isSubscribing {
                    try await self.service.subscribe(toSiteID: self.siteID, siteURL: self.siteURL)
                } else {
                    try await self.service.unsubscribe(fromSiteID: self.siteID, siteURL: self.siteURL)
                }
            } catch {
                Loggers.app.error("Could not toggle the liker's site subscription: \(error)")
                didSucceed = false
                self.isSubscribed = !isSubscribing
            }

            generator.notificationOccurred(didSucceed ? .success : .error)
            // The same notices the Reader posts for its own Subscribe buttons, including
            // the "enable notifications" action on a successful subscribe. The notice
            // window sits above the profile sheet, so it is visible while the sheet is open.
            ReaderHelpers.dispatchToggleFollowSiteMessage(
                siteTitle: self.siteTitle,
                siteID: NSNumber(value: self.siteID),
                follow: isSubscribing,
                success: didSucceed
            )
            self.isEnabled = true
            self.toggleTask = nil
        }
    }

    /// Re-reads the stored subscription. The sheet stays up while the site row presents a
    /// Reader stream for this same site, and that stream has its own Subscribe button, so
    /// the button here would otherwise show the state from when the sheet was opened.
    func refresh() {
        // A toggle in flight owns the state: it has already flipped the button, and reverts
        // it itself if the request fails. The store is behind it until the request settles.
        guard isEnabled else {
            return
        }
        isSubscribed = service.isSubscribed(toSiteID: siteID)
    }

    // MARK: - Stored subscription observer

    private func observeStoredSubscription(in context: NSManagedObjectContext?) {
        guard let context else {
            return
        }
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleObjectsChange(_:)),
            name: NSNotification.Name.NSManagedObjectContextObjectsDidChange,
            object: context
        )
    }

    @objc private func handleObjectsChange(_ notification: Foundation.Notification) {
        let changed = [NSInsertedObjectsKey, NSUpdatedObjectsKey, NSRefreshedObjectsKey]
            .reduce(into: Set<NSManagedObject>()) { changed, key in
                changed.formUnion(notification.userInfo?[key] as? Set<NSManagedObject> ?? [])
            }
        let changedThisSite = changed.contains { object in
            (object as? ReaderSiteTopic)?.siteID.int64Value == siteID
        }
        guard changedThisSite else {
            return
        }
        refresh()
    }
}

// MARK: - Service

@MainActor
protocol UserProfileSubscriptionServiceProtocol {
    /// The user ID of the WordPress.com account subscriptions are made with, or `nil`
    /// when there is no such account.
    var currentUserID: Int64? { get }

    /// Whether the account is subscribed to the site, from the Reader's locally stored
    /// subscriptions. Reading locally keeps opening a profile free of a network request,
    /// at the cost of showing "Subscribe" for a subscription the Reader has not stored yet
    /// — which ``subscribe(toSiteID:siteURL:)`` recovers from.
    func isSubscribed(toSiteID siteID: Int64) -> Bool

    /// `siteURL` is the site's own URL, which the Reader keys cached posts on alongside
    /// the site ID, and which unsubscribing falls back to when the ID is refused.
    func subscribe(toSiteID siteID: Int64, siteURL: String) async throws
    func unsubscribe(fromSiteID siteID: Int64, siteURL: String) async throws
}

struct UserProfileSubscriptionService: UserProfileSubscriptionServiceProtocol {
    private let coreDataStack: CoreDataStack

    /// `nonisolated` so the view model can name it as a default argument, which is
    /// evaluated outside the main actor even though the protocol is isolated to it.
    nonisolated init(coreDataStack: CoreDataStack = ContextManager.shared) {
        self.coreDataStack = coreDataStack
    }

    var currentUserID: Int64? {
        coreDataStack.performQuery { context in
            try? WPAccount.lookupDefaultWordPressComAccount(in: context)?.userID?.int64Value
        }
    }

    func isSubscribed(toSiteID siteID: Int64) -> Bool {
        coreDataStack.performQuery { context in
            let topic = try? ReaderSiteTopic.lookup(withSiteID: NSNumber(value: siteID), in: context)
            return topic?.following ?? false
        }
    }

    func subscribe(toSiteID siteID: Int64, siteURL: String) async throws {
        let service = ReaderSiteService(coreDataStack: coreDataStack)
        let api = restApi()
        try await withUnsafeThrowingContinuation { (continuation: UnsafeContinuation<Void, Error>) in
            service.followSite(
                withID: UInt(siteID),
                success: {
                    continuation.resume()
                },
                failure: { error in
                    // "Already following" is the one failure that leaves the account in the
                    // state the tap asked for. The locally stored subscriptions can be behind
                    // the account, so report it as a success rather than reverting the button
                    // to "Subscribe" for a site the account does subscribe to.
                    if Self.isAlreadyFollowingError(error) {
                        continuation.resume()
                        return
                    }
                    // `followSite` reports a follow that failed and a failure of the topic
                    // fetch it runs *after* a successful follow through this one block, so the
                    // error alone cannot say whether the account ended up subscribed. Ask it,
                    // and revert the button only for a follow that really did not happen.
                    ReaderSiteServiceRemote(wordPressComRestApi: api)
                        .checkSubscribedToSite(
                            byID: UInt(siteID),
                            success: { follows in
                                if follows {
                                    continuation.resume()
                                } else {
                                    continuation.resume(throwing: error)
                                }
                            },
                            failure: { _ in
                                continuation.resume(throwing: error)
                            }
                        )
                }
            )
        }
        setFollowing(true, forCachedPostsOfSiteWithID: siteID, url: siteURL)
    }

    func unsubscribe(fromSiteID siteID: Int64, siteURL: String) async throws {
        let service = ReaderSiteService(coreDataStack: coreDataStack)
        try await withUnsafeThrowingContinuation { (continuation: UnsafeContinuation<Void, Error>) in
            service.unfollowSite(
                withID: UInt(siteID),
                success: {
                    continuation.resume()
                },
                failure: { error in
                    // The unsubscribe counterpart of "already following": the account is
                    // already in the state the tap asked for, so reporting a failure would
                    // leave the button on "Subscribed" for a site it does not subscribe to.
                    if Self.isNotSubscribedError(error) {
                        continuation.resume()
                        return
                    }
                    // Unfollowing a deleted site by ID answers 403 on the v1.1 endpoint, so
                    // fall back to the less reliable URL method, as the Reader's own toggle
                    // does (see `toggleFollowingForSite:` in `ReaderTopicService.m`).
                    guard Self.isAuthorizationRequiredError(error) else {
                        continuation.resume(throwing: error)
                        return
                    }
                    service.unfollowSite(
                        atURL: siteURL,
                        success: {
                            continuation.resume()
                        },
                        failure: { _ in
                            continuation.resume(throwing: error)
                        }
                    )
                }
            )
        }
        setFollowing(false, forCachedPostsOfSiteWithID: siteID, url: siteURL)
    }

    /// Cached Reader posts carry their own `isFollowing`, which is what the post detail
    /// header and the post menu read. Every other subscription toggle keeps them in step,
    /// and a post left out of step offers an "Unsubscribe" that subscribes instead.
    private func setFollowing(_ following: Bool, forCachedPostsOfSiteWithID siteID: Int64, url siteURL: String) {
        // Those posts are matched on their stored `blogURL`, so the URL has to be the one
        // the Reader itself stores for the site: the Likes API answers `http://` for a site
        // the Reader has cached under `https://`, and matching nothing is silent. The
        // liker's own URL is the fallback for a site the Reader has no topic for.
        let storedSiteURL = coreDataStack.performQuery { context in
            (try? ReaderSiteTopic.lookup(withSiteID: NSNumber(value: siteID), in: context))?.siteURL
        }
        ReaderPostService(coreDataStack: coreDataStack)
            .setFollowing(
                following,
                forPostsFromSiteWithID: NSNumber(value: siteID),
                andURL: storedSiteURL ?? siteURL
            )
    }

    private func restApi() -> WordPressComRestApi {
        let token = coreDataStack.performQuery { context in
            try? WPAccount.lookupDefaultWordPressComAccount(in: context)?.authToken
        }
        return WordPressComRestApi.defaultApi(oAuthToken: token, userAgent: WPUserAgent.wordPress())
    }

    private static func isAlreadyFollowingError(_ error: Error) -> Bool {
        let error = error as NSError
        return error.domain == ReaderSiteServiceErrorDomain
            && error.code == Int(ReaderSiteServiceError.alreadyFollowingSite.rawValue)
    }

    private static func isNotSubscribedError(_ error: Error) -> Bool {
        let error = error as NSError
        return error.userInfo[WordPressComRestApi.ErrorKeyErrorCode] as? String == "are_not_subscribed"
    }

    private static func isAuthorizationRequiredError(_ error: Error) -> Bool {
        (error as NSError).code == WordPressComRestApiErrorCode.authorizationRequired.rawValue
    }
}
