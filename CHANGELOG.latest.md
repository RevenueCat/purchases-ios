## RevenueCat SDK
### 🐞 Bugfixes
* Read diagnostics as an EventBatch and warn when discarding malformed rows via Antonio Pallares (@ajpallares)
* Fix malformed rows trigger duplicate deliveries and stalls in the feature-event queue via Pol Miro (@polmiro)
* Count event file lines the same way when reading and acknowledging via Pol Miro (@polmiro)
* Fix event queue truncation at UTF-8 read boundaries via Pol Miro (@polmiro)
* Fix acknowledge only fetched ad-event rows via Pol Miro (@polmiro)
### 📦 Dependency Updates
* [RENOVATE] Update dependency revenuecat to v4.17.0 via RevenueCat Git Bot (@RCGitBot)
* [RENOVATE] Update dependency revenuecat to v4.16.0 via RevenueCat Git Bot (@RCGitBot)
### Storekit 2
#### ✨ New Features
* feat(storekit): support purchasing multiseat subscriptions via Will Taylor (@fire-at-will)

## RevenueCatUI SDK
### Paywallsv2
#### 🐞 Bugfixes
* fix(paywalls): deliver close events before UIKit dismissal via Takeichi Kanzaki Cabrera (@tkanzakic)
* fix(paywalls): use the price locale for countdown digits via Cesar de la Vega (@vegaro)

### 🔄 Other Changes
* DPoP request signing via Dave DeLong (@davedelong)
* feat(purchase tester): purchase seats in the purchase tester app via Will Taylor (@fire-at-will)
* Preserve user id for token refreshes via Dave DeLong (@davedelong)
* ci: bump timeout to 30min when generating swiftinterface files via Will Taylor (@fire-at-will)
* docs: apply README review follow-ups from #87 via Aloysius Paredes (@aloysius-rc)
* Update fallback URL product entitlement mapping snapshot via Antonio Pallares (@ajpallares)
* fix(tests): use dedicated product for virtual currency test via Rick (@rickvdl)
* [EXTERNAL] test: fix races in MockRemoteConfigManager's held reads (#8146) via @OlafAndreas via Álvaro Brey (@AlvaroBrey)
* feat(rules): evaluate rc.eventCount predicates via Cesar de la Vega (@vegaro)
* feat(checkpoints): store rule deliveries in SQLite via Cesar de la Vega (@vegaro)
* test: update product entitlement mapping snapshot via Rick (@rickvdl)
* [AUTOMATIC] test: sync audience fixtures from Khepri main via revenuecat-ci-cd-bot-pr-writer[bot] (@revenuecat-ci-cd-bot-pr-writer[bot])
* fix(tests): avoid duplicate events manager integration tests via Rick (@rickvdl)
* [AUTOMATIC] test: sync audience fixtures from Khepri main via revenuecat-ci-cd-bot-pr-writer[bot] (@revenuecat-ci-cd-bot-pr-writer[bot])
* fix(tests): prevent duplicate backend integration test runs via Rick (@rickvdl)
* chore: support audience test profiles without customer info via Facundo Menzella (@facumenzella)
* test: prevent offline customer info race in StoreKit 1 test via Rick (@rickvdl)
* fix(tests): run virtual currency integration tests with StoreKit 2 in addition to StoreKit 1 via Rick (@rickvdl)
* ci: align the all-tasks-succeeded setup with the other SDKs via Antonio Pallares (@ajpallares)
* ci: approve the full suite in the newest run-all-tests workflow via Antonio Pallares (@ajpallares)
* ci: rename the paywall fixture UI test job via Cesar de la Vega (@vegaro)
* test(storekit): stabilize purchase queue ordering tests via Rick (@rickvdl)
* test: synchronize backend integration test settings via Rick (@rickvdl)
* test: wait for pending renewal receipt posts via Rick (@rickvdl)
* Add all-tasks-succeeded job to CircleCI via Antonio Pallares (@ajpallares)
* ci: mirror main and release tags with the mirror-to-folder job via Álvaro Brey (@AlvaroBrey)
