@testable import RevenueCat
import RevenueCatUI
import SwiftUI
#if DEBUG && targetEnvironment(simulator)
import StoreKit
import StoreKitTest
#endif

@main
struct RcMaestroApp: App {

    #if DEBUG && targetEnvironment(simulator)
    private let storeKitTestSession: SKTestSession?
    #endif

    init() {
        #if DEBUG && targetEnvironment(simulator)
        self.storeKitTestSession = Self.makeStoreKitTestSession()
        if Self.isStoreKitWarmup {
            return
        }
        #endif

        Purchases.logLevel = WorkflowProfile.isEnabled ? .error : .verbose
        Purchases.proxyURL = Constants.proxyURL.flatMap { URL(string: $0) }

        // Set API base URL if provided (used in E2E tests)
        if let apiBaseURL = Constants.apiBaseURL {
            SystemInfo.apiBaseURL = apiBaseURL
        }

        Purchases.configure(
            with: .builder(withAPIKey: Constants.apiKey)
                .with(appUserID: Constants.appUserID)
                .with(dangerousSettings: .init(
                    autoSyncPurchases: true,
                    internalSettings: DangerousSettings.Internal(
                        forceServerErrorStrategy: .init { [strategy = Constants.forceServerErrorStrategy] request in
                            if let response = Self.workflowPreviewResponse(for: request) {
                                return response
                            }
                            return Self.forceServerErrorAction(for: request, strategy: strategy)
                        }
                    )
                ))
                .build()
        )
    }

    #if DEBUG && targetEnvironment(simulator)
    private static func makeStoreKitTestSession() -> SKTestSession? {
        guard UserDefaults.standard.string(forKey: "maestro_store") == "app_store" else { return nil }
        do {
            let session = try SKTestSession(configurationFileNamed: "app787ddb07e6")
            if UserDefaults.standard.object(forKey: "maestro_storekit_reset") == nil ||
                UserDefaults.standard.bool(forKey: "maestro_storekit_reset") {
                session.resetToDefaultState()
                session.clearTransactions()
            }
            session.disableDialogs = false
            return session
        } catch {
            fatalError("Unable to initialize Maestro StoreKit configuration: \(error)")
        }
    }
    #endif

    private static func forceServerErrorAction(
        for request: HTTPClient.Request,
        strategy: Constants.ForceServerErrorStrategy
    ) -> ForceServerErrorStrategy.Action {
        switch strategy {
        case .never:
            return .performRequest

        case .primaryBackendDown:
            // Remote config uses a separate request path whose primary URL is already the fallback backend,
            // so it does not have a fallbackUrlIndex. It is the only path that specifies isFallbackHostPath.
            if request.httpRequest.path.isFallbackHostPath {
                return .performRequest
            }
            return request.fallbackUrlIndex == nil ? .defaultServerError : .performRequest

        case .remoteConfigNetworkError:
            // No network for /v1/config only; offerings still resolve so a paywall is presentable.
            guard request.path.contains("config/") else { return .performRequest }
            return .serverErrorURL(URL(string: "http://127.0.0.1:1")!)

        case .backendServerError:
            // The restart must work without either Remote Config endpoint.
            return .defaultServerError
        }
    }

    private static func workflowPreviewResponse(for request: HTTPClient.Request) -> ForceServerErrorStrategy.Action? {
        guard request.httpRequest.additionalHeaders["X-RC-Workflow-Preview-Token"] == "maestro-fixture",
              let url = Bundle.main.url(forResource: "workflow_preview_start", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil) else {
            return nil
        }
        return .fakeResponse(response, data)
    }

    var body: some Scene {
        WindowGroup {
            #if DEBUG && targetEnvironment(simulator)
            if Self.isStoreKitWarmup {
                StoreKitWarmupView()
            } else {
                profileContent
            }
            #else
            profileContent
            #endif
        }
    }

    @ViewBuilder
    private var profileContent: some View {
        if WorkflowProfile.isEnabled {
            appContent
                .preferredColorScheme(.light)
                .dynamicTypeSize(.large)
                .environment(\.locale, Locale(identifier: "en_US"))
                .environment(\.layoutDirection, .leftToRight)
        } else {
            appContent
        }
    }

    @ViewBuilder
    private var appContent: some View {
        switch e2eTestFlow {
        case .some(let flow):
            flow.view
                .onOpenURL { url in
                    _ = Purchases.shared.presentPaywall(from: url)
                }
        case nil:
            ContentView()
        }
    }

    #if DEBUG && targetEnvironment(simulator)
    private static var isStoreKitWarmup: Bool {
        UserDefaults.standard.string(forKey: "maestro_store") == "app_store" &&
            UserDefaults.standard.bool(forKey: "maestro_storekit_warmup")
    }
    #endif

    /*
     Parses the launch argument with the e2e test flow to run
     */
    fileprivate var e2eTestFlow: E2ETestFlow? {
        guard let string = UserDefaults.standard.dictionaryRepresentation()["e2e_test_flow"] as? String else {
            return nil
        }

        return E2ETestFlow(rawValue: string)
    }
}

#if DEBUG && targetEnvironment(simulator)
private struct StoreKitWarmupView: View {
    @State private var status = "Connecting to StoreKit"

    var body: some View {
        Text(status)
            .task {
                do {
                    // Complete a StoreKit request before Maestro starts the real test process.
                    // The first process can return no products; the next launch must load the fixtures.
                    _ = try await Product.products(for: ["pro_monthly_subscription"])
                    status = "StoreKit warmup complete"
                } catch {
                    status = "StoreKit warmup failed: \(error.localizedDescription)"
                }
            }
    }
}
#endif

enum E2ETestFlow: String {
    case subscribeFromV1Paywall = "subscribe_from_v1_paywall"
    case subscribeFromV2Paywall = "subscribe_from_v2_paywall"
    case openWorkflow = "open_workflow"
    case openNoPaywall = "open_no_paywall"
    case openWorkflowPresented = "open_workflow_presented"
    case openWorkflowUIKit = "open_workflow_uikit"
    case openDefaultPackageVisibility = "open_default_package_visibility"
    case openDeveloperProvidedOffering = "open_developer_provided_offering"
    case checkpointResolution = "checkpoint_resolution"
    case offlineEntitlements = "offline_entitlements"
    case introOffers = "intro_offers"

    @ViewBuilder
    var view: some View {
        switch self {
        case .subscribeFromV1Paywall:
            E2ETestFlowView.SubscribeFromV1Paywall()
        case .subscribeFromV2Paywall:
            E2ETestFlowView.SubscribeFromV2Paywall()
        case .openWorkflow:
            E2ETestFlowView.OpenWorkflow()
        case .openNoPaywall:
            E2ETestFlowView.OpenNoPaywall()
        case .openWorkflowPresented:
            E2ETestFlowView.OpenWorkflowPresented()
        case .openWorkflowUIKit:
            E2ETestFlowView.OpenWorkflowUIKit()
        case .openDefaultPackageVisibility:
            E2ETestFlowView.OpenDefaultPackageVisibility()
        case .openDeveloperProvidedOffering:
            E2ETestFlowView.OpenDeveloperProvidedOffering()
        case .checkpointResolution:
            E2ETestFlowView.CheckpointResolution()
        case .offlineEntitlements:
            EntitlementView(identifier: "pro", fetchCurrentCustomerInfo: true)
        case .introOffers:
            E2ETestFlowView.IntroOffers()
        }
    }
}

enum E2ETestFlowView {}
