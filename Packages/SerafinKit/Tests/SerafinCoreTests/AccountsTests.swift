import Foundation
import JellyfinAPI
import Testing

@testable import SerafinCore

/// What `/Users/AuthenticateByName` and `/Users/AuthenticateWithQuickConnect` return, trimmed to what Fakeflix reads.
private func authenticationJSON(userID: String = "user-1", name: String = "Alice", token: String = "token-1")
    -> String
{
    #"{"User":{"Name":"\#(name)","Id":"\#(userID)","HasPassword":true},"AccessToken":"\#(token)","ServerId":"s"}"#
}

/// What `/System/Info/Public` returns for the server with `id`, with the address it gives for itself when there is one.
private func publicInfoJSON(id: String, localAddress: String? = nil) -> String {
    let local = localAddress.map { #","LocalAddress":"\#($0)""# } ?? ""
    return #"{"Id":"\#(id)","ServerName":"Home","Version":"10.10.7","ProductName":"Jellyfin Server"\#(local)}"#
}

/// What `/QuickConnect/Initiate` and `/QuickConnect/Connect` return.
private func quickConnectJSON(authenticated: Bool) -> String {
    #"{"Authenticated":\#(authenticated),"Secret":"quick-secret","Code":"246810","DeviceId":"d","AppName":"Fakeflix"}"#
}

/// Accounts on throwaway stores, talking to stubbed servers. Every test uses its own host.
private struct Harness {
    let secrets = InMemorySecretStore()
    let homeSnapshots: HomeSnapshotStore
    let accounts: Accounts

    init() throws {
        let directory = URL.temporaryDirectory.appending(path: "serafin-tests-\(UUID().uuidString)")
        homeSnapshots = HomeSnapshotStore(directory: directory.appending(path: "home"))
        accounts = Accounts(
            secrets: secrets,
            deviceName: "iPhone",
            version: "0.1.0",
            serverStore: ServerStore(fileURL: directory.appending(path: "servers.json")),
            defaults: try #require(UserDefaults(suiteName: "serafin-tests-\(UUID().uuidString)")),
            imageDiskCache: false,
            homeSnapshots: homeSnapshots,
            sessionConfiguration: { StubURLProtocol.configuration() }
        )
    }

    /// Saves a Home for `key` as if it had loaded.
    func saveHome(for key: SessionKey) async {
        await homeSnapshots.save(
            HomeSnapshot(date: .now, libraries: [], resume: [], nextUp: [], latest: [:]), for: key)
    }

    func hasSavedHome(_ key: SessionKey) async -> Bool {
        await homeSnapshots.snapshot(for: key) != nil
    }

    func server(on host: String) throws -> Server {
        Server(id: "server-\(host)", name: "Home", url: try #require(URL(string: "https://\(host)")))
    }

    func token(_ server: Server, _ userID: String) -> String? {
        secrets.get("token.\(server.id).\(userID)")
    }

    /// Signs in with a password against a stubbed server that accepts it.
    func signIn(to server: Server, as userID: String = "user-1", name: String = "Alice") async throws -> Account {
        let host = try #require(server.url.host())
        StubURLProtocol.stub(
            "\(host):443",
            path: "/Users/AuthenticateByName",
            .json(200, authenticationJSON(userID: userID, name: name, token: "token-\(userID)"))
        )
        return try await accounts.signIn(to: server, username: name, password: "password")
    }

    /// Starts Quick Connect against a stubbed server, which answers polls with `polls`.
    func startQuickConnect(on host: String, polls: StubURLProtocol.Reply...) async throws -> QuickConnectRequest {
        let server = try server(on: host)
        StubURLProtocol.stub("\(host):443", path: "/QuickConnect/Enabled", .json(200, "true"))
        StubURLProtocol.stub(
            "\(host):443", path: "/QuickConnect/Initiate", .json(200, quickConnectJSON(authenticated: false)))
        let replies: [StubURLProtocol.Reply] =
            polls.isEmpty ? [.json(200, quickConnectJSON(authenticated: false))] : polls
        StubURLProtocol.stubSequence("\(host):443", path: "/QuickConnect/Connect", replies)
        return try await accounts.startQuickConnect(on: server)
    }
}

@Suite struct PasswordSignInTests {
    @Test func savesTheTokenAndMakesTheAccountCurrent() async throws {
        let harness = try Harness()
        let server = try harness.server(on: "password.example.com")
        let account = try await harness.signIn(to: server)

        #expect(account.user == ServerUser(id: "user-1", name: "Alice"))
        #expect(harness.token(server, "user-1") == "token-user-1")
        #expect(try await harness.accounts.current() == account)
        let saved = try #require(try await harness.accounts.servers().first)
        #expect(saved.users == [account.user])
        #expect(saved.lastUserID == "user-1")
    }

    @Test func sendsTheCredentialsOnceWithTheDeviceIdentityAndNoToken() async throws {
        let harness = try Harness()
        _ = try await harness.signIn(to: try harness.server(on: "credentials.example.com"))
        let requests = StubURLProtocol.requests(to: "credentials.example.com:443", path: "/Users/AuthenticateByName")
        let request = try #require(requests.first)
        #expect(requests.count == 1)
        #expect(request.request.httpMethod == "POST")
        #expect(
            try JSONDecoder().decode([String: String].self, from: request.body) == [
                "Username": "Alice", "Pw": "password",
            ])
        #expect(request.authorization?.contains("Client=Fakeflix") == true)
        #expect(request.authorization?.contains("Token=") == false)
    }

    @Test func aWrongPasswordIsReportedAndNothingIsSaved() async throws {
        let harness = try Harness()
        let server = try harness.server(on: "wrong-password.example.com")
        StubURLProtocol.stub(
            "wrong-password.example.com:443",
            path: "/Users/AuthenticateByName",
            .json(401, #""Invalid username or password entered.""#)
        )
        await #expect(throws: SerafinError.invalidCredentials) {
            try await harness.accounts.signIn(to: server, username: "Alice", password: "wrong")
        }
        #expect(try await harness.accounts.current() == nil)
        #expect(try await harness.accounts.servers().isEmpty)
    }

    @Test func anUnreachableServerIsReported() async throws {
        let harness = try Harness()
        let server = try harness.server(on: "down.example.com")
        StubURLProtocol.stub("down.example.com:443", .failure(.cannotConnectToHost))
        await #expect(throws: SerafinError.serverUnreachable) {
            try await harness.accounts.signIn(to: server, username: "Alice", password: "password")
        }
    }

    @Test func otherServerErrorsCarryTheirStatus() async throws {
        let harness = try Harness()
        let server = try harness.server(on: "broken.example.com")
        StubURLProtocol.stub("broken.example.com:443", path: "/Users/AuthenticateByName", .json(500, "{}"))
        await #expect(throws: SerafinError.unexpectedResponse(status: 500)) {
            try await harness.accounts.signIn(to: server, username: "Alice", password: "password")
        }
    }

    @Test func passwordsNeverGoOverPlainHTTPToAPublicHost() async throws {
        let harness = try Harness()
        let server = Server(id: "public", name: "Public", url: try #require(URL(string: "http://public.example.com")))
        await #expect(throws: SerafinError.insecureTransport) {
            try await harness.accounts.signIn(to: server, username: "Alice", password: "password")
        }
        #expect(StubURLProtocol.lastRequest(to: "public.example.com:80") == nil)
    }
}

@Suite struct QuickConnectTests {
    @Test func theServersSignInUsersAreReadLoosely() async throws {
        let harness = try Harness()
        let server = try harness.server(on: "public-users.example.com")
        let users = #"""
            [{"Name":"Alice","Id":"u1","HasPassword":true,"PrimaryImageTag":"t1","Policy":{"IsAdministrator":true}},
             {"Name":"  Kids ","Id":"u2","HasPassword":false},
             {"Name":"No ID"},
             {"Name":"","Id":"u3"},
             {"Name":"Bram","Id":"u4"}]
            """#
        StubURLProtocol.stub("public-users.example.com:443", path: "/Users/Public", .json(200, users))

        let found = try await harness.accounts.publicUsers(on: server)
        #expect(found.map(\.name) == ["Alice", "Kids", "Bram"])
        #expect(found.map(\.hasPassword) == [true, false, true])
        #expect(found.first?.imageTag == "t1")
        let request = try #require(
            StubURLProtocol.requests(to: "public-users.example.com:443", path: "/Users/Public").first)
        #expect(request.request.value(forHTTPHeaderField: "Authorization")?.contains("Token=") != true)
    }

    @Test func aLongListOfUsersIsCut() {
        let many = (0..<100).map { #"{"Name":"User \#($0)","Id":"u\#($0)"}"# }.joined(separator: ",")
        let users = PublicUser.list(from: Data("[\(many)]".utf8), limit: Accounts.maximumPublicUsers)
        #expect(users.count == Accounts.maximumPublicUsers)
        #expect(PublicUser.list(from: Data(#"{"Name":"Alice"}"#.utf8), limit: 10).isEmpty)
    }

    @Test func quickConnectIsOnOffOrUnknown() async throws {
        let harness = try Harness()
        let on = try harness.server(on: "qc-on.example.com")
        let off = try harness.server(on: "qc-off.example.com")
        let down = try harness.server(on: "qc-down.example.com")
        StubURLProtocol.stub("qc-on.example.com:443", path: "/QuickConnect/Enabled", .json(200, "true"))
        StubURLProtocol.stub("qc-off.example.com:443", path: "/QuickConnect/Enabled", .json(200, "false"))

        #expect(await harness.accounts.isQuickConnectEnabled(on: on) == true)
        #expect(await harness.accounts.isQuickConnectEnabled(on: off) == false)
        #expect(await harness.accounts.isQuickConnectEnabled(on: down) == nil)
    }

    @Test func picturesBeforeSignInCarryNoToken() async throws {
        let harness = try Harness()
        let artwork = try await harness.accounts.signInArtwork(for: try harness.server(on: "pictures.example.com"))
        #expect(artwork.authorization.contains("DeviceId="))
        #expect(!artwork.authorization.contains("Token="))
        let url = try #require(artwork.urls.userImageURL(userID: "u1", tag: "t1"))
        #expect(url.path() == "/UserImage")
    }

    @Test func signsInOnceTheCodeIsApproved() async throws {
        let harness = try Harness()
        let host = "quick.example.com"
        StubURLProtocol.stub(
            "\(host):443",
            path: "/Users/AuthenticateWithQuickConnect",
            .json(200, authenticationJSON(userID: "user-2", name: "Bob", token: "token-2"))
        )
        let request = try await harness.startQuickConnect(
            on: host,
            polls: .json(200, quickConnectJSON(authenticated: false)), .json(200, quickConnectJSON(authenticated: true))
        )
        #expect(request.code == "246810")

        let account = try await harness.accounts.finishQuickConnect(request, pollingEvery: .milliseconds(1))
        #expect(account.user == ServerUser(id: "user-2", name: "Bob"))
        #expect(harness.token(request.server, "user-2") == "token-2")
        #expect(try await harness.accounts.current() == account)
        #expect(StubURLProtocol.requests(to: "\(host):443", path: "/QuickConnect/Connect").count == 2)
        let exchange = try #require(
            StubURLProtocol.requests(to: "\(host):443", path: "/Users/AuthenticateWithQuickConnect").first
        )
        #expect(try JSONDecoder().decode([String: String].self, from: exchange.body) == ["Secret": "quick-secret"])
    }

    @Test func reportsWhenTheServerHasItTurnedOff() async throws {
        let harness = try Harness()
        let server = try harness.server(on: "no-quick.example.com")
        StubURLProtocol.stub("no-quick.example.com:443", path: "/QuickConnect/Enabled", .json(200, "false"))
        await #expect(throws: SerafinError.quickConnectDisabled) {
            try await harness.accounts.startQuickConnect(on: server)
        }
        #expect(StubURLProtocol.requests(to: "no-quick.example.com:443", path: "/QuickConnect/Initiate").isEmpty)
    }

    @Test func reportsAnExpiredCode() async throws {
        let harness = try Harness()
        let request = try await harness.startQuickConnect(
            on: "expired.example.com", polls: .json(404, #""Unknown secret""#))
        await #expect(throws: SerafinError.quickConnectExpired) {
            try await harness.accounts.finishQuickConnect(request, pollingEvery: .milliseconds(1))
        }
    }

    @Test func givesUpWhenTimeRunsOut() async throws {
        let harness = try Harness()
        let request = try await harness.startQuickConnect(on: "slow.example.com")
        await #expect(throws: SerafinError.quickConnectExpired) {
            try await harness.accounts.finishQuickConnect(
                request,
                pollingEvery: .milliseconds(1),
                giveUpAfter: .milliseconds(20)
            )
        }
        #expect(try await harness.accounts.current() == nil)
    }

    @Test func ridesOutABriefDropInTheConnection() async throws {
        let harness = try Harness()
        let host = "flaky.example.com"
        StubURLProtocol.stub(
            "\(host):443",
            path: "/Users/AuthenticateWithQuickConnect",
            .json(200, authenticationJSON())
        )
        let request = try await harness.startQuickConnect(
            on: host,
            polls: .failure(.networkConnectionLost), .failure(.timedOut),
            .json(200, quickConnectJSON(authenticated: true))
        )
        let account = try await harness.accounts.finishQuickConnect(request, pollingEvery: .milliseconds(1))
        #expect(account.user.id == "user-1")
    }

    @Test(.timeLimit(.minutes(1)))
    func cancellingStopsTheWaiting() async throws {
        let harness = try Harness()
        let request = try await harness.startQuickConnect(on: "cancelled.example.com")
        let accounts = harness.accounts
        let waiting = Task { try await accounts.finishQuickConnect(request, pollingEvery: .milliseconds(5)) }
        try await Task.sleep(for: .milliseconds(30))
        waiting.cancel()
        await #expect(throws: CancellationError.self) { try await waiting.value }
    }
}

@Suite struct AccountManagementTests {
    @Test func signingOutEndsTheSessionAndForgetsTheToken() async throws {
        let harness = try Harness()
        let server = try harness.server(on: "sign-out.example.com")
        let account = try await harness.signIn(to: server)
        StubURLProtocol.stub("sign-out.example.com:443", path: "/Sessions/Logout", .json(204, ""))

        try await harness.accounts.signOut(account.key)

        #expect(harness.token(server, "user-1") == nil)
        #expect(try await harness.accounts.current() == nil)
        #expect(try await harness.accounts.servers().first?.users.isEmpty == true)
        let logout = try #require(
            StubURLProtocol.requests(to: "sign-out.example.com:443", path: "/Sessions/Logout").first)
        #expect(logout.request.httpMethod == "POST")
        #expect(logout.authorization?.contains("Token=token-user-1") == true)
    }

    @Test func signingOutWorksWhileTheServerIsDown() async throws {
        let harness = try Harness()
        let server = try harness.server(on: "sign-out-offline.example.com")
        let account = try await harness.signIn(to: server)
        StubURLProtocol.stub(
            "sign-out-offline.example.com:443", path: "/Sessions/Logout", .failure(.notConnectedToInternet))

        try await harness.accounts.signOut(account.key)

        #expect(harness.token(server, "user-1") == nil)
        #expect(try await harness.accounts.current() == nil)
    }

    @Test func switchingAccountsChangesTheCurrentOne() async throws {
        let harness = try Harness()
        let server = try harness.server(on: "family.example.com")
        let alice = try await harness.signIn(to: server, as: "user-1", name: "Alice")
        let bob = try await harness.signIn(to: server, as: "user-2", name: "Bob")
        #expect(try await harness.accounts.current()?.user == bob.user)

        try await harness.accounts.switchTo(alice.key)

        #expect(try await harness.accounts.current()?.user == alice.user)
        let saved = try #require(try await harness.accounts.servers().first)
        #expect(saved.users.map(\.name) == ["Alice", "Bob"])
        #expect(saved.lastUserID == "user-1")
    }

    @Test func switchingToAnAccountThatIsNotSignedInIsRefused() async throws {
        let harness = try Harness()
        await #expect(throws: SerafinError.notSignedIn) {
            try await harness.accounts.switchTo(SessionKey(serverID: "nowhere", userID: "nobody"))
        }
    }

    @Test func aSelectionWhoseTokenHasGoneIsCleared() async throws {
        let harness = try Harness()
        let server = try harness.server(on: "lost-token.example.com")
        _ = try await harness.signIn(to: server)
        harness.secrets.delete("token.\(server.id).user-1")
        #expect(try await harness.accounts.current() == nil)
    }

    @Test func removingAServerSignsEveryoneOutAndForgetsItsPin() async throws {
        let harness = try Harness()
        let host = "removed.example.com"
        let server = try harness.server(on: host)
        _ = try await harness.signIn(to: server, as: "user-1", name: "Alice")
        _ = try await harness.signIn(to: server, as: "user-2", name: "Bob")
        let certificate = try #require(TestCertificates.a1.flatMap(CertificateFingerprint.init(certificate:)))
        try await harness.accounts.trust(certificate, for: ServerAddress.parse(host))
        StubURLProtocol.stub("\(host):443", path: "/Sessions/Logout", .json(204, ""))

        try await harness.accounts.remove(serverID: server.id)

        #expect(try await harness.accounts.servers().isEmpty)
        #expect(try await harness.accounts.current() == nil)
        #expect(harness.token(server, "user-1") == nil)
        #expect(harness.token(server, "user-2") == nil)
        #expect(try PinStore(secrets: harness.secrets).pin(for: host) == nil)
        #expect(StubURLProtocol.requests(to: "\(host):443", path: "/Sessions/Logout").count == 2)
    }

    @Test func reAddingAServerAtANewAddressKeepsItsUsers() async throws {
        let harness = try Harness()
        let server = try harness.server(on: "old-address.example.com")
        _ = try await harness.signIn(to: server)
        StubURLProtocol.stub(
            "new-address.example.com:443",
            path: "/System/Info/Public",
            .json(
                200, #"{"Id":"\#(server.id)","ServerName":"Moved","Version":"10.10.7","ProductName":"Jellyfin Server"}"#
            )
        )

        let connected = try await harness.accounts.connect(to: ServerAddress.parse("new-address.example.com"))
        let saved = try await harness.accounts.add(connected)

        #expect(saved.url.absoluteString == "https://new-address.example.com")
        // The old address stays, for wherever the server still answers there.
        #expect(
            saved.addresses.map(\.absoluteString) == [
                "https://old-address.example.com", "https://new-address.example.com",
            ])
        #expect(saved.name == "Moved")
        #expect(saved.users.map(\.id) == ["user-1"])
        #expect(try await harness.accounts.current()?.server.url == saved.url)
    }

    @Test func aRenamedServerTakesItsNewName() async throws {
        let harness = try Harness()
        let server = try harness.server(on: "renamed.example.com")
        _ = try await harness.signIn(to: server)
        StubURLProtocol.stub(
            "renamed.example.com:443",
            path: "/System/Info/Public",
            .json(
                200,
                #"{"Id":"\#(server.id)","ServerName":"Living Room","Version":"10.10.7","ProductName":"Jellyfin Server"}"#
            )
        )

        #expect(await harness.accounts.refreshName(ofServer: server.id))
        let saved = try #require(try await harness.accounts.servers().first)
        #expect(saved.name == "Living Room")
        #expect(saved.users.map(\.id) == ["user-1"])
        #expect(await harness.accounts.refreshName(ofServer: server.id) == false)
    }

    @Test func anotherServerAtTheAddressLeavesTheNameAlone() async throws {
        let harness = try Harness()
        let server = try harness.server(on: "replaced.example.com")
        _ = try await harness.signIn(to: server)
        StubURLProtocol.stub(
            "replaced.example.com:443",
            path: "/System/Info/Public",
            .json(
                200, #"{"Id":"someone-else","ServerName":"Other","Version":"10.10.7","ProductName":"Jellyfin Server"}"#)
        )

        #expect(await harness.accounts.refreshName(ofServer: server.id) == false)
        #expect(try await harness.accounts.servers().first?.name == "Home")
    }

    @Test func anUnreachableServerKeepsItsName() async throws {
        let harness = try Harness()
        let server = try harness.server(on: "unreachable-rename.example.com")
        _ = try await harness.signIn(to: server)

        #expect(await harness.accounts.refreshName(ofServer: server.id) == false)
        #expect(try await harness.accounts.servers().first?.name == "Home")
    }

    @Test func eachAccountHasOneLibraryUntilItSignsOut() async throws {
        let harness = try Harness()
        let account = try await harness.signIn(to: try harness.server(on: "library.example.com"))
        let first = try await harness.accounts.library(for: account)
        #expect(first === (try await harness.accounts.library(for: account)))
        #expect(first.userID == "user-1")

        try await harness.accounts.signOut(account.key)

        await #expect(throws: SerafinError.notSignedIn) { try await harness.accounts.library(for: account) }
    }

    @Test func artworkCarriesTheAccountsTokenInItsHeader() async throws {
        let harness = try Harness()
        let account = try await harness.signIn(to: try harness.server(on: "artwork.example.com"))
        let artwork = try await harness.accounts.artwork(for: account)
        #expect(artwork.authorization.contains(#"Token="token-user-1""#))
        #expect(artwork.urls.serverURL == account.server.url)
    }

    @Test func eachAccountsLibraryKeepsItsHomeOnTheDevice() async throws {
        let harness = try Harness()
        let host = "kept-home.example.com"
        let account = try await harness.signIn(to: try harness.server(on: host))
        for path in ["/UserViews", "/UserItems/Resume", "/Shows/NextUp"] {
            StubURLProtocol.stub("\(host):443", path: path, .json(200, #"{"Items":[]}"#))
        }
        let home = try await harness.accounts.library(for: account).home()
        #expect(await harness.homeSnapshots.snapshot(for: account.key) == home)
    }

    @Test func signingOutForgetsOnlyThatAccountsSavedHome() async throws {
        let harness = try Harness()
        let host = "forget-home.example.com"
        let server = try harness.server(on: host)
        let alice = try await harness.signIn(to: server, as: "user-1", name: "Alice")
        let bob = try await harness.signIn(to: server, as: "user-2", name: "Bob")
        await harness.saveHome(for: alice.key)
        await harness.saveHome(for: bob.key)
        StubURLProtocol.stub("\(host):443", path: "/Sessions/Logout", .json(204, ""))

        try await harness.accounts.signOut(alice.key)

        #expect(await !harness.hasSavedHome(alice.key))
        #expect(await harness.hasSavedHome(bob.key))
    }

    @Test func removingAServerForgetsItsUsersSavedHomes() async throws {
        let harness = try Harness()
        let host = "removed-homes.example.com"
        let server = try harness.server(on: host)
        let alice = try await harness.signIn(to: server, as: "user-1", name: "Alice")
        let bob = try await harness.signIn(to: server, as: "user-2", name: "Bob")
        await harness.saveHome(for: alice.key)
        await harness.saveHome(for: bob.key)
        StubURLProtocol.stub("\(host):443", path: "/Sessions/Logout", .json(204, ""))

        try await harness.accounts.remove(serverID: server.id)

        #expect(await !harness.hasSavedHome(alice.key))
        #expect(await !harness.hasSavedHome(bob.key))
    }

    @Test func clearingCachesForgetsEverySavedHome() async throws {
        let harness = try Harness()
        let first = try await harness.signIn(to: try harness.server(on: "clear-first.example.com"))
        let second = try await harness.signIn(to: try harness.server(on: "clear-second.example.com"))
        await harness.saveHome(for: first.key)
        await harness.saveHome(for: second.key)

        await harness.accounts.clearCaches()

        #expect(await !harness.hasSavedHome(first.key))
        #expect(await !harness.hasSavedHome(second.key))
    }

    @Test func eachAccountHasOneClientCarryingItsToken() async throws {
        let harness = try Harness()
        let account = try await harness.signIn(to: try harness.server(on: "client.example.com"))
        let first = try await harness.accounts.client(for: account)
        let second = try await harness.accounts.client(for: account)
        #expect(first === second)
        #expect(first.accessToken == "token-user-1")
    }
}

@Suite struct ServerAddressAccountsTests {
    /// Signs in to a server at `host`, and stubs the public info of the server at each of `others`, given as host and
    /// port, as `server` or as the server with the ID given beside it.
    private func signedIn(
        on host: String, _ harness: Harness, answering others: [String: String?] = [:]
    ) async throws -> Server {
        let server = try harness.server(on: host)
        _ = try await harness.signIn(to: server)
        for (hostAndPort, id) in others {
            StubURLProtocol.stub(
                hostAndPort, path: "/System/Info/Public", .json(200, publicInfoJSON(id: id ?? server.id)))
        }
        return server
    }

    @Test func anAddressIsAddedOnlyWhereTheSameServerAnswers() async throws {
        let harness = try Harness()
        let server = try await signedIn(
            on: "added.example.com", harness,
            answering: ["192.168.71.10:8096": nil, "192.168.71.11:8096": "someone-else"])

        let home = try await harness.accounts.connect(to: ServerAddress.parse("http://192.168.71.10:8096"))
        let saved = try #require(try await harness.accounts.addAddress(home, toServer: server.id))
        #expect(saved.addresses.map(\.absoluteString) == ["https://added.example.com", "http://192.168.71.10:8096"])
        // Fakeflix carries on at the address in use until it finds the new one answers better.
        #expect(saved.url == server.url)
        #expect(try await harness.accounts.current()?.server.addresses == saved.addresses)

        let other = try await harness.accounts.connect(to: ServerAddress.parse("http://192.168.71.11:8096"))
        await #expect(throws: SerafinError.differentServer) {
            try await harness.accounts.addAddress(other, toServer: server.id)
        }
        #expect(try await harness.accounts.servers().first?.addresses == saved.addresses)
    }

    @Test func aServerWithFourAddressesTakesNoMore() async throws {
        let harness = try Harness()
        let server = try await signedIn(
            on: "four.example.com", harness,
            answering: Dictionary(uniqueKeysWithValues: (20...23).map { ("192.168.72.\($0):8096", String?.none) }))
        for last in 20...22 {
            let connected = try await harness.accounts.connect(
                to: ServerAddress.parse("http://192.168.72.\(last):8096"))
            try await harness.accounts.addAddress(connected, toServer: server.id)
        }

        let fifth = try await harness.accounts.connect(to: ServerAddress.parse("http://192.168.72.23:8096"))
        await #expect(throws: SerafinError.tooManyAddresses) {
            try await harness.accounts.addAddress(fifth, toServer: server.id)
        }
        #expect(try await harness.accounts.servers().first?.addresses.count == Server.maximumAddresses)
    }

    @Test func movingToAnotherAddressKeepsTheSignInAndMakesANewClient() async throws {
        let harness = try Harness()
        let server = try await signedIn(on: "moving.example.com", harness, answering: ["192.168.73.10:8096": nil])
        let account = try #require(try await harness.accounts.current())
        let before = try await harness.accounts.client(for: account)
        let home = try await harness.accounts.connect(to: ServerAddress.parse("http://192.168.73.10:8096"))
        try await harness.accounts.addAddress(home, toServer: server.id)

        #expect(try await harness.accounts.useAddress(home.server.url, forServer: server.id))
        #expect(try await harness.accounts.useAddress(home.server.url, forServer: server.id) == false)

        let moved = try #require(try await harness.accounts.current())
        #expect(moved.key == account.key)
        #expect(moved.server.url == home.server.url)
        let after = try await harness.accounts.client(for: moved)
        #expect(after !== before)
        #expect(after.configuration.url == home.server.url)
        #expect(after.accessToken == "token-user-1")
    }

    @Test func theBestAddressFollowsTheNetwork() async throws {
        let harness = try Harness()
        let server = try await signedIn(
            on: "best.example.com", harness, answering: ["best.example.com:443": nil, "192.168.74.10:8096": nil])
        let home = try await harness.accounts.connect(to: ServerAddress.parse("http://192.168.74.10:8096"))
        #expect(await harness.accounts.bestAddress(ofServer: server.id, prefersLocal: true) == nil)
        try await harness.accounts.addAddress(home, toServer: server.id)

        #expect(await harness.accounts.bestAddress(ofServer: server.id, prefersLocal: true) == home.server.url)
        #expect(await harness.accounts.bestAddress(ofServer: server.id, prefersLocal: false) == server.url)
        let both: Set<URL> = [server.url, home.server.url]
        #expect(await harness.accounts.answeringAddresses(ofServer: server.id) == both)
    }

    @Test func removingAnAddressForgetsItsPinUnlessAnotherAddressHasTheSameHost() async throws {
        let harness = try Harness()
        let server = try await signedIn(
            on: "pin-a.example.com", harness, answering: ["pin-a.example.com:8920": nil, "pin-b.example.com:443": nil])
        for address in ["https://pin-a.example.com:8920", "https://pin-b.example.com"] {
            let connected = try await harness.accounts.connect(to: ServerAddress.parse(address))
            try await harness.accounts.addAddress(connected, toServer: server.id)
        }
        let certificate = try #require(TestCertificates.a1.flatMap(CertificateFingerprint.init(certificate:)))
        try await harness.accounts.trust(certificate, for: ServerAddress.parse("pin-a.example.com"))
        try await harness.accounts.trust(certificate, for: ServerAddress.parse("pin-b.example.com"))
        let pins = PinStore(secrets: harness.secrets)

        let pinB = try #require(URL(string: "https://pin-b.example.com"))
        try await harness.accounts.removeAddress(pinB, fromServer: server.id)
        #expect(try pins.pin(for: "pin-b.example.com") == nil)

        // The address in use goes, but its host's pin stays for the address on the other port.
        try await harness.accounts.removeAddress(server.url, fromServer: server.id)
        #expect(try pins.pin(for: "pin-a.example.com") != nil)
        let moved = try #require(try await harness.accounts.current())
        #expect(moved.server.url.absoluteString == "https://pin-a.example.com:8920")
        #expect(moved.server.addresses == [moved.server.url])
    }

    @Test func theAddressAServerGivesForItselfIsOfferedWhereItAnswers() async throws {
        let harness = try Harness()
        let server = try await signedIn(on: "offer.example.com", harness, answering: ["192.168.75.10:8096": nil])
        StubURLProtocol.stub(
            "offer.example.com:443", path: "/System/Info/Public",
            .json(200, publicInfoJSON(id: server.id, localAddress: "http://192.168.75.10:8096")))
        let saved = try #require(try await harness.accounts.servers().first)

        let offered = try #require(await harness.accounts.suggestedAddress(for: saved))
        #expect(offered.server.url.absoluteString == "http://192.168.75.10:8096")
        #expect(offered.security == TransportSecurity.unencryptedOnPrivateNetwork)

        // Once it's saved, it isn't offered again.
        try await harness.accounts.addAddress(offered, toServer: server.id)
        let withIt = try #require(try await harness.accounts.servers().first)
        #expect(await harness.accounts.suggestedAddress(for: withIt) == nil)
    }

    @Test(arguments: [
        // An address only the server's container can reach, where nothing answers.
        "http://172.17.0.2:8096",
        // An address where another server answers.
        "http://192.168.76.11:8096",
        // A remote address, which isn't for home.
        "https://elsewhere.example.com",
    ])
    func anAddressTheServerDoesntAnswerAtFromHereIsNotOffered(_ localAddress: String) async throws {
        let harness = try Harness()
        let server = try await signedIn(
            on: "no-offer.example.com", harness,
            answering: ["192.168.76.11:8096": "someone-else", "elsewhere.example.com:443": nil])
        let info = try PublicServerInfo(
            validating: PublicSystemInfo(
                id: server.id, localAddress: localAddress, productName: "Jellyfin Server", serverName: "Home",
                version: "10.10.7"))
        let saved = try #require(try await harness.accounts.servers().first)

        #expect(await harness.accounts.suggestedAddress(for: saved, reportedBy: info) == nil)
    }
}
