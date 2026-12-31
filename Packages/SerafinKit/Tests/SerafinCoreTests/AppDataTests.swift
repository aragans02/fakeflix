import Foundation
import Testing

@testable import SerafinCore

@Suite struct AppDataTests {
    @Test func onlyATestCopyKeepsItsDataApart() {
        #expect(AppData.isTest("uk.aragan.fakeflix.testhost"))
        #expect(!AppData.isTest("uk.aragan.fakeflix"))
        #expect(!AppData.isTest("uk.aragan.fakeflix.mac"))
        #expect(!AppData.isTest(nil))

        let parent = URL.applicationSupportDirectory
        #expect(AppData.folder(in: parent, isTestCopy: true) != parent)
        #expect(AppData.name("uk.aragan.fakeflix", isTestCopy: true) != "uk.aragan.fakeflix")
    }

    /// Moving any of these would sign people out or lose their downloads.
    @Test func theAppsOwnPlacesStayWhereTheyWere() {
        #expect(AppData.folder(in: .applicationSupportDirectory, isTestCopy: false) == .applicationSupportDirectory)
        #expect(AppData.name("uk.aragan.fakeflix", isTestCopy: false) == "uk.aragan.fakeflix")
        #expect(
            ServerStore.defaultFileURL
                == .applicationSupportDirectory.appending(path: "Fakeflix/servers.json", directoryHint: .notDirectory))
        #expect(
            DownloadStore.defaultDirectory
                == .applicationSupportDirectory.appending(path: "Fakeflix/Downloads", directoryHint: .isDirectory))
        #expect(KeychainSecretStore().service == "uk.aragan.fakeflix")
        #expect(DownloadTransfers.backgroundIdentifier == "uk.aragan.fakeflix.downloads")
    }
}
