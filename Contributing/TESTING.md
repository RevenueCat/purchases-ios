# Where to test behavior

| What changed? | How to check it | When it runs on a PR |
| --- | --- | --- |
| SDK logic, state, or serialization | Choose [UnitTests](../Tests/UnitTests/), [StoreKitUnitTests](../Tests/StoreKitUnitTests/), or [RevenueCatUITests](../Tests/RevenueCatUITests/). Generate the target with Tuist, such as `tuist generate UnitTests`. Run the affected tests in Xcode. | The reduced suite runs core and RevenueCatUI tests on each push. |
| StoreKit purchases and renewals | Follow the [StoreKit test reliability guide](STOREKIT_TESTING.md). Use [StoreKitUnitTests](../Tests/StoreKitUnitTests/) for local StoreKit behavior and [BackendIntegrationTests](../Tests/BackendIntegrationTests/) for receipt posting and ownership. | Run the jobs for the [plans covering each concrete test](#backend-integration-test-plans). For example, `backend-integration-tests-offline` covers both SK1 and SK2 offline tests. |
| Paywall interaction or accessibility | PaywallFixtures tests run without a network connection. They use local offerings and customer data and simulate purchases. Add a [local fixture](../Tests/TestingApps/PaywallFixtures/) and an [XCUITest](../Tests/TestingApps/PaywallFixturesUITests/) for behavior such as package selection after a tab change. Run `tuist generate PaywallFixturesUITests`, then `bundle exec fastlane ios paywall_accessibility_ui_tests`. | The full suite runs the job. To request it separately, comment `@RCGitBot please test run-paywall-accessibility-ui-tests`. |
| Screenshots of a specific paywall or multipage flow | [ExternalPaywallFixture](../Tests/TestingApps/ExternalPaywallFixture/) renders the JSON request that the screenshot script supplies through `PAYWALL_REQUEST`. The SDK uses the workflow and test products from that file. The script waits for `snapshot-ready`, taps through the flow, and takes screenshots. | The paywall fixture UI test job runs the [renderer launch tests](../Tests/TestingApps/ExternalPaywallFixtureUITests/). |
| Paywall appearance | Use [RevenueCatUI snapshot tests](../Tests/RevenueCatUITests/) for layout, colors, and text styles. Open the Sentry snapshot comparison linked on the PR to compare images. | Each push starts the PaywallsTester preview job. The full suite also uploads V1 and V2 template screenshots. |
| Complete app flows | Use [Maestro flows](../Projects/AutomatedSDKTestsApp/maestro/) for purchases, entitlement updates, and workflow navigation. | The full suite runs Maestro. For workflow navigation, comment `@RCGitBot please test run-workflow-maestro-tests`. |
| Peak memory | Run the [PerformanceTests](../Tests/PerformanceTests/) scheme against its checked-in baseline. See the [local command and baseline procedure](../AGENTS.md#performance-tests). | `performance-tests` runs on each push. |
| Main-thread CPU during workflow navigation | Use the [workflow CPU benchmark](#workflow-cpu-benchmark) to compare both revisions on one simulator. | CI runs it on `main` for changes to workflow navigation, paywall views, or the benchmark. On a PR, comment `@RCGitBot please test workflow-instruments`. |

See [development setup](DEVELOPMENT.md) for local test dependencies. To request the full suite on a PR, comment `@RCGitBot please test`. Check actual VoiceOver speech and focus order manually.

## Backend integration test plans

Each concrete `TestClass/testMethod()` should run in exactly one of the [split CI plans](../BackendIntegrationTests/). The aggregate `All` and `All-CI` plans are separate and do not count toward this rule.

1. Choose the plan for the behavior under test. The `BackendIntegrationTests` target is split across `SK1`, `SK2`, `Offline`, and `Other`. The `CustomEntitlements` plan runs the separate `BackendCustomEntitlementsIntegrationTests` target.
2. Check `skippedTests` in every plan that runs the target. Leave the test enabled in its intended plan and exclude it from the others. Skip the whole class when all its tests belong elsewhere, or use `TestClass/testMethod()` for individual exceptions. An existing class exclusion already covers new methods.
3. Check inherited tests under each concrete class. For example, `StoreKit1IntegrationTests/testUserCanMakePurchaseAfterTransferBlocked()` belongs in `SK1`, while the inherited `StoreKit2IntegrationTests/testUserCanMakePurchaseAfterTransferBlocked()` belongs in `SK2`.

## Workflow CPU benchmark

The benchmark measures main-thread CPU time for each of the two Continue taps in the `default_workflows` fixture. The timer starts when the SDK accepts forward navigation. It stops when the SDK completes the transition. Maestro presents the paywall before the first measurement and checks each destination.

The job builds the base and candidate with Release optimization. It installs both on the same simulator and checks the SDK binary, workflow revision, and display settings for each run. After one warm-up per build, it measures six pairs. Each build goes first three times.

On `main`, CI compares the commit with its first parent. On a branch, it compares the checkout with its merge base with `main`. The job runs automatically on `main` when the commit changes a benchmark or navigation path. To request the same job manually, set `requested_jobs=workflow-instruments`.

### Run locally

Set the AutomatedSDK Test Store key in `Local.xcconfig`. Install the repository tools and Maestro. Disable Reduce Motion on the simulator. Run the command from the repository root.

```sh
bundle exec fastlane ios workflow_trace base:<git-revision> output:/tmp/workflow-change
```

Use a new output directory for each run. The lane selects an iPhone 17 with iOS 27.3 by default. Add `device:<UDID>` to select another simulator. The candidate includes local changes.

### Read the result

`samples.json` contains each measured CPU time in execution order. `summary.json` gives the median of the six candidate-minus-base differences for each tap in milliseconds.

If one tap uses more CPU in all six pairs, the job runs six fresh pairs. It lists a tap under `repeated_increases` if all twelve pairs show an increase for that tap. The measurements are diagnostic. If the base predates the timer, the job skips the comparison and records the reason in `summary.json`. A missing measurement, a changed fixture, or a failed journey fails the job.
