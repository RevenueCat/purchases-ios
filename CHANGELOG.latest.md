## RevenueCat SDK
### ✨ New Features
* feat(ads): configure initial ad recording flag via Pol Miro (@polmiro)
* feat(ads): control recording of new ad events via Pol Miro (@polmiro)
### 🐞 Bugfixes
* fix: include BackendTestInitializers in tuist StoreKitUnitTests build via Will Taylor (@fire-at-will)
* fix(iam): refresh a stale id_token before login and retry without link_to_id via Germán Lena (@glena)
* Default intro eligibility warm-up to userInitiated priority via Antonio Pallares (@ajpallares)
### 📦 Dependency Updates
* [RENOVATE] Update dependency fastlane-plugin-revenuecat_internal to v0.4.0 via RevenueCat Git Bot (@RCGitBot)
* [RENOVATE] Update dependency revenuecat to v6 via RevenueCat Git Bot (@RCGitBot)
* [RENOVATE] Update dependency revenuecat to v4.17.1 via RevenueCat Git Bot (@RCGitBot)

## RevenueCatUI SDK
### 🐞 Bugfixes
* Fix(paywalls): locale overrode store currency symbol via Jacob Rakidzich (@JZDesign)
### Paywallsv2
#### ✨ New Features
* feat(paywalls): fall back across CDNs for paywall videos via Josh Holtz (@joshdholtz)
* feat(paywalls): fall back across configured CDNs for paywall assets via Josh Holtz (@joshdholtz)
#### 🐞 Bugfixes
* fix(paywalls): let the paywall scroll when a custom component can't use the drag via Andy Boedo (@aboedo)
### Customer Center
#### 🐞 Bugfixes
* fix: prevent duplicate Customer Center refund, survey, and offer actions via Facundo Menzella (@facumenzella)

### 🔄 Other Changes
* test(storekit): stabilize unfinished transaction polling via Rick (@rickvdl)
* refactor: require explicit receipt metadata flags via Rick (@rickvdl)
* test(ads): stop ad-event tests deadlocking on iOS 15/16 via Will Taylor (@fire-at-will)
* fix(test): fix flaky offline integration test via Will Taylor (@fire-at-will)
* Remove the redundant local CocoaPods CI test via Antonio Pallares (@ajpallares)
* Test Git-sourced CocoaPods installation via Antonio Pallares (@ajpallares)
* docs: fix typos in DocC comments via Will Taylor (@fire-at-will)
* fix: preserve transaction ID when syncing cached metadata via Rick (@rickvdl)
* fix: preserve SDK-originated state when syncing cached metadata via Rick (@rickvdl)
* feat(iam): read the rejected param of error responses and the exp of JWTs via Germán Lena (@glena)
* refactor(iam): extract token refresh helpers via Germán Lena (@glena)
* refactor(ads): centralize ad-event dispatch via Pol Miro (@polmiro)
* [AUTOMATIC] predicate_conformance_v1.json update via revenuecat-ci-cd-bot-pr-writer[bot] (@revenuecat-ci-cd-bot-pr-writer[bot])
* Chore(deps): Bump addressable from 2.9.1 to 2.10.0 in /Tests/InstallationTests/CocoapodsInstallation via dependabot[bot] (@dependabot[bot])
* chore: release RevenueCatAds to purchases-ios-ads via Peter Porfy (@peterporfy)
* fix: measure main-thread CPU for each Continue tap in the workflow benchmark via Facundo Menzella (@facumenzella)
* ci: run the release train for the release-train-ios schedule via Antonio Pallares (@ajpallares)
* Stop publishing CocoaPods on iOS releases via Antonio Pallares (@ajpallares)
* ci: skip release checks once the release branch is tagged via Álvaro Brey (@AlvaroBrey)
* refactor: move quantity validation to PurchaseParamsValidator via Will Taylor (@fire-at-will)
* ci: install precompiled Linux gems in Docker Ruby jobs via Álvaro Brey (@AlvaroBrey)
* test(storekit): wait for observer transactions to leave SK1 queue via Rick (@rickvdl)
* fix(tests): remove timeout from AdServices attribution test via Rick (@rickvdl)
* [AUTOMATIC] test: sync audience fixtures from Khepri main via revenuecat-ci-cd-bot-pr-writer[bot] (@revenuecat-ci-cd-bot-pr-writer[bot])
* test(storekit): make product cache eligibility tests deterministic via Rick (@rickvdl)
* ci: pass workflow CPU checks that rule out a regression via Facundo Menzella (@facumenzella)
