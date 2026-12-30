#if targetEnvironment(macCatalyst)
    import JellyfinAPI
    import SerafinCore
    import SerafinDesign
    import SwiftUI
    import WebKit

    /// The server's own pages: its dashboard for administrators, and its full web app for anything Fakeflix has no
    /// screen for, such as photos and e-books.
    ///
    /// The pages get a sign-in of their own, made with Quick Connect when the tab opens and ended when it closes, so
    /// they never see the app's token and signing out in them doesn't sign the app out. It's kept in memory only.
    struct ServerTab: View {
        private enum Page: String, Hashable { case dashboard, web }
        private enum Phase { case loading, ready(WebSession), failed(UserMessage) }

        @Environment(AppSession.self) private var session
        @State private var page = Page.web
        @State private var isAdministrator = false
        @State private var phase = Phase.loading

        var body: some View {
            NavigationStack {
                content
                    .navigationTitle(session.account?.server.name ?? "")
                    .navigationBarTitleDisplayMode(.inline)
                    // Over the page rather than in the toolbar, whose middle a Mac window doesn't show.
                    .safeAreaInset(edge: .top) {
                        if isAdministrator {
                            Picker(selection: $page) {
                                Text("Dashboard", bundle: .module, comment: "The server's admin pages.")
                                    .tag(Page.dashboard)
                                Text("Web App", bundle: .module, comment: "The server's own web app.")
                                    .tag(Page.web)
                            } label: {
                                EmptyView()
                            }
                            .pickerStyle(.segmented)
                            .fixedSize()
                            .padding(.vertical, Spacing.small)
                        }
                    }
                    .profileToolbar()
                    .hidesBarInBackground()
            }
            .task(id: session.account?.key) { await open() }
        }

        @ViewBuilder private var content: some View {
            switch phase {
            case .loading:
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            case .failed(let message):
                FailureState(message: message) { Task { await open() } }
            case .ready(let web):
                WebPages(web: web, path: page == .dashboard ? "/dashboard" : "/home")
                    .ignoresSafeArea(edges: .bottom)
            }
        }

        private func open() async {
            phase = .loading
            guard let client = session.client, let account = session.account else { return }
            isAdministrator = (try? await session.library?.isAdministrator()) ?? false
            page = isAdministrator ? .dashboard : .web
            do {
                phase = .ready(try await WebSession.open(for: account, client: client))
            } catch {
                phase = .failed(UserMessage(SerafinError.translating(error, statuses: [401: .quickConnectDisabled])))
            }
        }
    }

    /// A sign-in for the server's own pages, separate from the app's.
    @MainActor final class WebSession {
        let base: URL
        let credentials: String
        private let client: JellyfinClient

        private init(base: URL, credentials: String, client: JellyfinClient) {
            self.base = base
            self.credentials = credentials
            self.client = client
        }

        /// Asks for a Quick Connect code as a new device and approves it as the signed-in user.
        static func open(for account: Account, client: JellyfinClient) async throws -> WebSession {
            let own = client.configuration
            func configuration(token: String?) -> JellyfinClient.Configuration {
                JellyfinClient.Configuration(
                    url: own.url, accessToken: token, client: "\(own.client) Web", deviceName: own.deviceName,
                    deviceID: "\(own.deviceID)-web", version: own.version)
            }
            let visitor = JellyfinClient(configuration: configuration(token: nil), sessionConfiguration: .ephemeral)
            let request = try await visitor.send(Paths.initiateQuickConnect).value
            guard let code = request.code, let secret = request.secret else { throw SerafinError.quickConnectDisabled }
            _ = try await client.data(for: Paths.authorizeQuickConnect(code: code, userID: account.user.id))
            let result = try await visitor.send(Paths.authenticateWithQuickConnect(QuickConnectDto(secret: secret)))
                .value
            guard let token = result.accessToken else { throw SerafinError.notSignedIn }
            // What Jellyfin's web app keeps for a server it's signed in to.
            let saved: [String: Any] = [
                "Servers": [
                    [
                        "Id": account.server.id, "Name": account.server.name, "ManualAddress": own.url.absoluteString,
                        "LastConnectionMode": 2, "DateLastAccessed": Int(Date.now.timeIntervalSince1970 * 1000),
                        "UserId": account.user.id, "AccessToken": token,
                    ]
                ]
            ]
            let data = try JSONSerialization.data(withJSONObject: saved)
            return WebSession(
                base: own.url, credentials: String(decoding: data, as: UTF8.self),
                client: JellyfinClient(configuration: configuration(token: token), sessionConfiguration: .ephemeral))
        }

        isolated deinit {
            Task { [client] in _ = try? await client.send(Paths.reportSessionEnded) }
        }
    }

    /// Shows the server's pages, and opens anything elsewhere in the browser.
    private struct WebPages: UIViewRepresentable {
        let web: WebSession
        let path: String

        func makeCoordinator() -> Coordinator { Coordinator(base: web.base) }

        func makeUIView(context: Context) -> WKWebView {
            let configuration = WKWebViewConfiguration()
            configuration.websiteDataStore = .nonPersistent()
            // Only the server's own page, in the main frame, gets the sign-in.
            if let text = try? JSONSerialization.data(
                withJSONObject: [web.credentials, web.base.host() ?? ""]),
                let literal = String(data: text, encoding: .utf8)
            {
                let script = """
                    (function (given) {
                        if (location.hostname.toLowerCase() !== given[1].toLowerCase()) return;
                        if (sessionStorage.getItem('fakeflix')) return;
                        sessionStorage.setItem('fakeflix', '1');
                        localStorage.setItem('jellyfin_credentials', given[0]);
                        localStorage.setItem('enableAutoLogin', 'true');
                    })(\(literal));
                    """
                configuration.userContentController.addUserScript(
                    WKUserScript(source: script, injectionTime: .atDocumentStart, forMainFrameOnly: true))
            }
            let view = WKWebView(frame: .zero, configuration: configuration)
            view.navigationDelegate = context.coordinator
            view.uiDelegate = context.coordinator
            view.isOpaque = false
            view.backgroundColor = .black
            show(in: view, context)
            return view
        }

        func updateUIView(_ view: WKWebView, context: Context) {
            if context.coordinator.path != path { show(in: view, context) }
        }

        private func show(in view: WKWebView, _ context: Context) {
            let isFirst = context.coordinator.path == nil
            context.coordinator.path = path
            if isFirst {
                let page = web.base.appending(path: "web/index.html").absoluteString + "#" + path
                if let url = URL(string: page) { view.load(URLRequest(url: url)) }
            } else {
                view.evaluateJavaScript("location.hash = '\(path)'")
            }
        }

        @MainActor final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate {
            let base: URL
            var path: String?

            init(base: URL) { self.base = base }

            func webView(
                _ webView: WKWebView, decidePolicyFor action: WKNavigationAction
            ) async -> WKNavigationActionPolicy {
                guard let url = action.request.url, action.targetFrame?.isMainFrame != false else { return .allow }
                if url.host() == base.host(), url.port == base.port, url.scheme == base.scheme { return .allow }
                openOutside(url)
                return .cancel
            }

            func webView(
                _ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                for action: WKNavigationAction, windowFeatures: WKWindowFeatures
            ) -> WKWebView? {
                if let url = action.request.url { openOutside(url) }
                return nil
            }

            /// Web addresses only: a page can't open files or other apps.
            private func openOutside(_ url: URL) {
                guard url.scheme == "https" || url.scheme == "http" else { return }
                UIApplication.shared.open(url)
            }
        }
    }
#endif
