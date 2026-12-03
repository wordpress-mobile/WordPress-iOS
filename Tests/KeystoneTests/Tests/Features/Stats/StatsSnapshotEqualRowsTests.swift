import Foundation
import Testing
import UIKit
import WordPressKit
import WordPressSharedObjC
@testable import WordPress

/// Covers Stats tables whose rows can be equal, such as two followers with the same name, avatar
/// and subscription age. UIKit raises `NSInternalInconsistencyException` for equal snapshot items;
/// the tests catch it so a failure ends the test, not the test process.
@MainActor
struct StatsSnapshotEqualRowsTests {

    @Test func followerListedTwiceShowsBothRows() throws {
        let insightsStore = StatsInsightsStore()
        let detailsDelegate = MockDetailsDelegate()
        let referrerDelegate = MockReferrerDelegate()
        let viewModel = SiteStatsDetailsViewModel(
            detailsDelegate: detailsDelegate,
            referrerDelegate: referrerDelegate,
            insightsStore: insightsStore,
            periodStore: StatsPeriodStore()
        )
        viewModel.fetchDataFor(statSection: .insightsFollowersWordPress)
        let subscribed = Date(timeIntervalSinceNow: -60 * 24 * 60 * 60)
        let follower = { (name: String) in
            StatsFollower(name: name, subscribedDate: subscribed, avatarURL: URL(string: "https://example.com/\(name)"))
        }
        insightsStore.state.allDotComFollowers = StatsDotComFollowersInsight(
            dotComFollowersCount: 4,
            topDotComFollowers: [follower("first"), follower("same"), follower("same"), follower("last")]
        )
        insightsStore.state.allDotComFollowersStatus = .success

        let snapshot = try snapshot { viewModel.tableViewSnapshot() }

        #expect(names(in: snapshot) == ["first", "same", "same", "last"])
    }

    @Test func singleSectionSnapshotKeepsEqualRows() throws {
        let rows = [row("a"), row("b"), row("a"), row("a")]

        let snapshot = try snapshot { .singleSectionSnapshot(rows) }

        #expect(names(in: snapshot) == ["a", "b", "a", "a"])
    }

    @Test func multiSectionSnapshotKeepsEqualRows() throws {
        let rows = [row("a"), row("a")]

        let snapshot = try snapshot { .multiSectionSnapshot(rows) }

        #expect(snapshot.numberOfSections == 2)
        #expect(names(in: snapshot) == ["a", "a"])
    }

    @Test func equalRowsInTwoSectionsStayDistinct() throws {
        let snapshot = try snapshot {
            var snapshot = ImmuTableDiffableDataSourceSnapshot()
            snapshot.addSection([row("a")])
            snapshot.addSection([row("a"), row("b")])
            return snapshot
        }

        #expect(snapshot.numberOfSections == 2)
        #expect(names(in: snapshot) == ["a", "a", "b"])
    }

    @Test func distinctRowsKeepTheirIdentity() throws {
        let rows = [row("a"), row("b")]

        let snapshot = try snapshot { .singleSectionSnapshot(rows) }

        #expect(snapshot.itemIdentifiers == rows.map { AnyHashableImmuTableRow(immuTableRow: $0) })
    }

    @Test func removingOneOfTwoEqualRowsKeepsTheFirstItem() throws {
        let before = try snapshot { .singleSectionSnapshot([row("a"), row("b"), row("a")]) }
        let after = try snapshot { .singleSectionSnapshot([row("b"), row("a")]) }

        // The diffable data source keeps an item when the new snapshot has an equal one.
        #expect(before.itemIdentifiers.map { after.indexOfItem($0) != nil } == [true, true, false])
    }
}

// MARK: - Helpers

private extension StatsSnapshotEqualRowsTests {
    func row(_ name: String) -> DetailDataRow {
        DetailDataRow(
            rowData: StatsTotalRowData(name: name, data: "1", statSection: .insightsFollowersWordPress),
            detailsDelegate: nil,
            hideIndentedSeparator: true,
            hideFullSeparator: true
        )
    }

    func names(in snapshot: ImmuTableDiffableDataSourceSnapshot) -> [String] {
        snapshot.itemIdentifiers.compactMap { ($0.immuTableRow as? DetailDataRow)?.rowData.name }
    }

    func snapshot(
        _ build: () -> ImmuTableDiffableDataSourceSnapshot
    ) throws -> ImmuTableDiffableDataSourceSnapshot {
        var snapshot = ImmuTableDiffableDataSourceSnapshot()
        try WPException.objcTry {
            snapshot = build()
        }
        return snapshot
    }

    final class MockDetailsDelegate: SiteStatsDetailsDelegate {}

    final class MockReferrerDelegate: SiteStatsReferrerDelegate {
        func showReferrerDetails(_ data: StatsTotalRowData) {}
    }
}
