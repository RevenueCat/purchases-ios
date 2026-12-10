## RevenueCat SDK
### ✨ New Features
* feat(storekit): support suppressing multiseat invitation sheet via Will Taylor (@fire-at-will)
### 🐞 Bugfixes
* Limit retries for 304 responses without an ETag via Toni Rico (@tonidero)
* Improve ETag cache validation via Toni Rico (@tonidero)
* fix(paywalls): capture workflow preview selection by value via Rick (@rickvdl)
* fix(storekit): preserve priority when posting unfinished transactions via Rick (@rickvdl)
* fix(purchase tester): .with(seats:) availability fix via Will Taylor (@fire-at-will)
### 📦 Dependency Updates
* [RENOVATE] Update ruby-dependencies to v0.7.10 via RevenueCat Git Bot (@RCGitBot)
* [RENOVATE] Update dependency fastlane-plugin-revenuecat_internal to v0.5.0 via RevenueCat Git Bot (@RCGitBot)
* [RENOVATE] Update dependency revenuecat to v6.1.0 via RevenueCat Git Bot (@RCGitBot)
### Storekit 2
#### ✨ New Features
* feat(storekit): present OS owned multiseat invitation sheet with UIKit APIs via Will Taylor (@fire-at-will)

## RevenueCatUI SDK
### ✨ New Features
* feat: use the start screen in workflow preview links via Facundo Menzella (@facumenzella)
* feat: Support checkpoint variant preview links via Facundo Menzella (@facumenzella)
* feat(checkpoints): forward SDK Flow events to listeners via Takeichi Kanzaki Cabrera (@tkanzakic)
* feat(checkpoints): report completion and errors via Takeichi Kanzaki Cabrera (@tkanzakic)
### 🐞 Bugfixes
* fix(RevenueCatUI): restore PaywallView main actor isolation via Rick (@rickvdl)
### Paywallsv2
#### ✨ New Features
* feat(checkpoints): apply frequency caps with per-user delivery history via Cesar de la Vega (@vegaro)
* feat(Paywalls): Support footer side-by-side layout via Jacob Rakidzich (@JZDesign)
* feat(paywalls): decode glass_effect on stacks via Tomás Ruiz-López (@truizlop)
* feat(checkpoints): forward paywall lifecycle events via Takeichi Kanzaki Cabrera (@tkanzakic)
* feat: let iOS flows branch on their entry checkpoint via Facundo Menzella (@facumenzella)
#### 🐞 Bugfixes
* fix(paywalls): Size the video player to its slot via Jacob Rakidzich (@JZDesign)
* fix: fix custom variable targeting in workflow branches via Facundo Menzella (@facumenzella)
* fix: pause carousel auto-advance on inactive workflow pages via Facundo Menzella (@facumenzella)
* fix(paywalls): ensure web view heros bleed into the safe area via Jamie Holwill (@jholwill)
### Customer Center
#### 🐞 Bugfixes
* Hide the current subscription in Customer Center change plans via Facundo Menzella (@facumenzella)
* CC-668 | Stop ticket form crash on long dictation and raise limits via Rosie Watson (@RosieWatson)

### 🔄 Other Changes
* other(test): remove ios 27 test workaround via Will Taylor (@fire-at-will)
* ci: run update-error-codes from the SDK folder via Álvaro Brey (@AlvaroBrey)
* ci: test with Xcode and iOS 27.2 via Rick (@rickvdl)
* other(purchase-tester): remember the last fetched product ID via Will Taylor (@fire-at-will)
* chore: read each error's log category from the generated error codes via Álvaro Brey (@AlvaroBrey)
* test(paywalls): fix UIKit workflow teardown on older iOS versions via Takeichi Kanzaki Cabrera (@tkanzakic)
* fix(checkpoints): provide user ID in workflow presenter test via Rick (@rickvdl)
* docs(agents): add test reliability guidelines via Rick (@rickvdl)
* fix(storekit): skip offline consumable test on iOS 27 via Rick (@rickvdl)
* chore: add generated error code 43, `itemNotPurchasedError` via Álvaro Brey (@AlvaroBrey)
* ci: load deploy keys for other repositories when running in the monorepo via Álvaro Brey (@AlvaroBrey)
* ci: attach the release context to the docs, RCT Tester and app bump jobs via Álvaro Brey (@AlvaroBrey)
* feat(checkpoints): carry checkpoint type into hit events via Takeichi Kanzaki Cabrera (@tkanzakic)
* test(storekit): wait for first purchase deliveries before purchasing again via Toni Rico (@tonidero)
* ci: open hotfixes from the SDK folder via Álvaro Brey (@AlvaroBrey)
* test(storekit): wait for existing SK2 transaction visibility via Rick (@rickvdl)
*  chore: fix local paywall fixtures using validate endpoint via Facundo Menzella (@facumenzella)
* chore: check outcomes in iOS audience coverage fixtures via Facundo Menzella (@facumenzella)
* test(paywalls): add an ExternalPaywallFixture app that renders a paywall from a request file via Leti Esperón (@letiesperon)
* test: stabilize presented offering context integration test via Rick (@rickvdl)
* refactor(checkpoints): address listener review feedback via Takeichi Kanzaki Cabrera (@tkanzakic)
* feat(checkpoints): expose hybrid listener SPI via Takeichi Kanzaki Cabrera (@tkanzakic)
* feat(checkpoints): add hit and resolution listeners via Takeichi Kanzaki Cabrera (@tkanzakic)
* refactor(checkpoints): reuse invocation trace IDs via Takeichi Kanzaki Cabrera (@tkanzakic)
* test: make invalid signature offerings test independent of cached offerings via Toni Rico (@tonidero)
* fix: restore PaywallValidationTester build via Tomás Ruiz-López (@truizlop)
* test(storekit): count only the purchase request in Is-Retryable test via Toni Rico (@tonidero)
* chore(ads): remove unnecessary cache invalidation via Peter Porfy (@peterporfy)
* test(ads): give ad event flush test the same timeout as its helper via Toni Rico (@tonidero)
* test(storekit): wait longer for the initial customer info stream value via Toni Rico (@tonidero)
* feat(checkpoints): match timing and frequency predicates via Cesar de la Vega (@vegaro)
* [AUTOMATIC] test: sync audience fixtures from Khepri main via revenuecat-ci-cd-bot-pr-writer[bot] (@revenuecat-ci-cd-bot-pr-writer[bot])
* test(storekit): stabilize offline transaction recovery via Rick (@rickvdl)
* test(storekit): wait for finished transaction state via Rick (@rickvdl)
* refactor: combine workflow prewarming paths to reduce CPU usage via Rick (@rickvdl)
* test: isolate custom entitlements test retries via Rick (@rickvdl)
* ci: read the repo name from origin and tag releases with the SDK folder via Antonio Pallares (@ajpallares)
* ci: skip the folder mirror when CI runs from the monorepo via Antonio Pallares (@ajpallares)
