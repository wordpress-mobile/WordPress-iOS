import Testing
import UIKit
@testable import WordPress

@MainActor
struct LogOutAlertTests {
    @Test func titleWarnsAboutOneLocalPost() {
        #expect(
            LogOutAlert.title(localPostCount: 1)
                == "You have changes to 1 post that hasn't been uploaded to your site. Logging out now will delete those changes. Log out anyway?"
        )
    }

    @Test func titleWarnsAboutSeveralLocalPosts() {
        #expect(
            LogOutAlert.title(localPostCount: 3)
                == "You have changes to 3 posts that haven’t been uploaded to your site. Logging out now will delete those changes. Log out anyway?"
        )
    }

    @Test func alertOffersCancelAndLogOut() {
        let alert = LogOutAlert.make(localPostCount: 1, logOut: {})

        #expect(
            alert.title
                == "You have changes to 1 post that hasn't been uploaded to your site. Logging out now will delete those changes. Log out anyway?"
        )
        #expect(alert.actions.map(\.title) == ["Cancel", "Log Out"])
        #expect(alert.actions.map(\.style) == [.cancel, .destructive])
    }
}
