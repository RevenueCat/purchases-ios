//
// Created by RevenueCat on 3/2/20.
// Copyright (c) 2020 Purchases. All rights reserved.
//

@testable @_spi(Internal) import RevenueCat

class MockIdentityManager: IdentityManager {

    var identifyError: Error?
    var identifyCalled = false
    var resetCalled = false
    var mockIsAnonymous = false
    var mockAppUserID: String

    let mockAttributeSyncing = MockAttributeSyncing()

    init(mockAppUserID: String, mockDeviceCache: MockDeviceCache) {
        let mockSystemInfo = MockSystemInfo(platformInfo: nil,
                                            finishTransactions: false,
                                            preferredLocalesProvider: .mock())
        let mockBackend = MockBackend()

        self.mockAppUserID = mockAppUserID

        super.init(deviceCache: mockDeviceCache,
                   systemInfo: mockSystemInfo,
                   backend: mockBackend,
                   customerInfoManager: MockCustomerInfoManager(
                    offlineEntitlementsManager: MockOfflineEntitlementsManager(),
                    operationDispatcher: MockOperationDispatcher(),
                    deviceCache: mockDeviceCache,
                    backend: mockBackend,
                    transactionFetcher: MockStoreKit2TransactionFetcher(),
                    transactionPoster: MockTransactionPoster(),
                    systemInfo: mockSystemInfo
                   ),
                   tokenManager: MockTokenManager(),
                   attributeSyncing: self.mockAttributeSyncing,
                   appUserID: mockAppUserID)
    }

    override var currentAppUserID: String {
        if mockIsAnonymous {
            return "$RCAnonymousID:ff68f26e432648369a713849a9f93b58"
        } else {
            return mockAppUserID
        }
    }

    override var currentUserIsAnonymous: Bool {
        return mockIsAnonymous
    }

    var mockNeedsIAMLogin = false

    override var needsIAMLogin: Bool {
        return mockNeedsIAMLogin
    }

    // MARK: - LogIn

    var mockLogInResult: IdentityAPI.LogInResponse!
    var invokedLogIn = false
    var invokedLogInCount = 0
    var invokedLogInParametersList: [String] = []

    override func logIn(appUserID: String, completion: @escaping IdentityAPI.LogInResponseHandler) {
        self.invokedLogIn = true
        self.invokedLogInCount += 1
        self.invokedLogInParametersList.append(appUserID)

        completion(self.mockLogInResult)
    }

    // MARK: - LogIn (Identity / IAM)

    var mockLogInWithIdentityResult: IdentityAPI.LogInResponse!
    var invokedLogInWithIdentity = false
    var invokedLogInWithIdentityCount = 0
    var invokedLogInWithIdentityParametersList: [Identity] = []
    var invokedLogInWithIdentityLinkingList: [IdentityLinking] = []
    /// When `true`, the completion is kept in `pendingLogInWithIdentityCompletion` instead of being invoked.
    var holdsLogInWithIdentityCompletion = false
    var pendingLogInWithIdentityCompletion: IdentityAPI.LogInResponseHandler?
    /// Runs while the login is in progress, before it completes.
    var onLogInWithIdentity: (() -> Void)?

    override func logIn(identity: Identity,
                        linking: IdentityLinking,
                        completion: @escaping IdentityAPI.LogInResponseHandler) {
        self.invokedLogInWithIdentity = true
        self.invokedLogInWithIdentityCount += 1
        self.invokedLogInWithIdentityParametersList.append(identity)
        self.invokedLogInWithIdentityLinkingList.append(linking)

        self.onLogInWithIdentity?()
        if self.holdsLogInWithIdentityCompletion {
            self.pendingLogInWithIdentityCompletion = completion
        } else {
            completion(self.mockLogInWithIdentityResult)
        }
    }

    // MARK: - LogOut

    var mockLogOutError: PurchasesError?
    var invokedLogOut = false
    var invokedLogOutCount = 0
    /// When `true`, the completion is kept in `pendingLogOutCompletion` instead of being invoked.
    var holdsLogOutCompletion = false
    var pendingLogOutCompletion: ((PurchasesError?) -> Void)?

    override func logOut(completion: @escaping (PurchasesError?) -> Void) {
        self.invokedLogOut = true
        self.invokedLogOutCount += 1

        if self.holdsLogOutCompletion {
            self.pendingLogOutCompletion = completion
        } else {
            completion(self.mockLogOutError)
        }
    }

    var invokedSwitchUser = false
    var invokedSwitchUserCount = 0
    var invokedSwitchUserParametersList: [String] = []
    override func switchUser(to newAppUserID: String) {
        self.invokedSwitchUser = true
        self.invokedSwitchUserCount += 1
        self.invokedSwitchUserParametersList.append(newAppUserID)
    }

}

extension MockIdentityManager: @unchecked Sendable {}
