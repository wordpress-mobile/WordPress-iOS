#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

extern NSString * const WPTabBarCurrentlySelectedScreenSites;
extern NSString * const WPTabBarCurrentlySelectedScreenReader;
extern NSString * const WPTabBarCurrentlySelectedScreenNotifications;
extern NSNotificationName const WPTabBarHeightChangedNotification;

@class MeViewController;
@class MySitesCoordinator;
@class NotificationsViewController;
@class ReaderPresenter;
@class AdaptiveTabRootViewController;
@class AppSidebarCoordinator;

@interface WPTabBarController : UITabBarController

@property (nonatomic, strong, nullable) AppSidebarCoordinator *appSidebarCoordinator;

@property (nonatomic, strong, readonly, nullable) NotificationsViewController *notificationsViewController;
@property (nonatomic, strong, readonly) UINavigationController *notificationsNavigationController;
@property (nonatomic, strong, readonly) AdaptiveTabRootViewController *notificationsRootViewController;
@property (nonatomic, strong, readonly) UINavigationController *readerNavigationController;
@property (nonatomic, strong, readonly) AdaptiveTabRootViewController *readerRootViewController;
@property (nonatomic, strong, readonly, nonnull) MeViewController *meViewController;
@property (nonatomic, strong, readonly, nonnull) UINavigationController *meNavigationController;
@property (nonatomic, strong, readonly, nonnull) MySitesCoordinator *mySitesCoordinator;
@property (nonatomic, strong, readonly, nullable) ReaderPresenter *readerPresenter;
/// Whether the Reader tab shows the Moved-to-Jetpack poster instead of the live Reader.
@property (nonatomic, assign, readonly) BOOL shouldUseStaticReader;
/// Whether the Notifications tab shows the Moved-to-Jetpack poster instead of the live list.
/// Changing it replaces the Notifications screens and keeps the tab and its columns.
@property (nonatomic, assign) BOOL shouldUseStaticNotifications;

- (instancetype)initWithStaticScreens:(BOOL)shouldUseStaticScreens;
- (instancetype)initWithStaticReader:(BOOL)shouldUseStaticReader
                 staticNotifications:(BOOL)shouldUseStaticNotifications;

- (NSString *)currentlySelectedScreen;

- (void)showMySitesTab;
- (void)showReaderTab;
- (void)showMeTab;

- (void)updateNotificationBadgeVisibility;

/// Runs `update` now, or in `viewDidAppear:` when tabs are installed but the view
/// has not completed its first appearance. Tab image changes after setup go
/// through this method; the implementation explains the iOS 26 constraint.
- (void)performTabBarItemUpdate:(void (^)(void))update;

@end

NS_ASSUME_NONNULL_END
