## RevenueCat SDK
### 🐞 Bugfixes
* fix(ios): \[EXTERNAL\] remove dangling LegacySwiftExample symlink (RevenueCat/purchases-ios#8332) via @joeboyscout04 ([`f50f152`](https://github.com/RevenueCat/purchases-ios/commit/f50f152d91001bdeba365ab6d4ef5a8d6470a2e1)) via Rick (@rickvdl) ([RevenueCat/purchases#748](https://github.com/RevenueCat/purchases/pull/748))
* fix(ios): ignore floating-point noise in prices per period ([`400ee0d`](https://github.com/RevenueCat/purchases-ios/commit/400ee0d3010449b49e0f207faeb6b2779f6f7969)) via Monika Mateska (@MonikaMateska) ([RevenueCat/purchases#723](https://github.com/RevenueCat/purchases/pull/723))
### 📦 Dependency Updates
* ci: Update dependency revenuecat to v9.0.1 ([`ee67260`](https://github.com/RevenueCat/purchases-ios/commit/ee6726087e4588f3e1997b7daf20801ac78b8573)) via RevenueCat Git Bot (@RCGitBot) ([RevenueCat/purchases#711](https://github.com/RevenueCat/purchases/pull/711))
* \[RENOVATE\] Update dependency nokogiri to v1.19.8 (ios) ([`db83870`](https://github.com/RevenueCat/purchases-ios/commit/db83870d0d6da12c8cbf7c9208f26e5961d27ab5)) via RevenueCat Git Bot (@RCGitBot) ([RevenueCat/purchases#710](https://github.com/RevenueCat/purchases/pull/710))

## RevenueCatUI SDK
### ✨ New Features
* feat(paywalls): send interactions on every flow step on iOS ([`4772543`](https://github.com/RevenueCat/purchases-ios/commit/47725432aefc5f95e66e201f5abf728b4fc68b95)) via Tomás Ruiz-López (@truizlop) ([RevenueCat/purchases#717](https://github.com/RevenueCat/purchases/pull/717))
### 🐞 Bugfixes
* fix(paywalls): show the checkpoint pending payment message on regular paywalls ([`87f0233`](https://github.com/RevenueCat/purchases-ios/commit/87f02334dbc3d49f51d63de2fca25cb0630367a5)) via Vinh P. Dinh (@vpdn) ([RevenueCat/purchases#763](https://github.com/RevenueCat/purchases/pull/763))
* fix(paywalls): update the package selection correctly on iOS 15 and 16 ([`152a4bd`](https://github.com/RevenueCat/purchases-ios/commit/152a4bd04b7628a17ee78bda59c4433dcbd392b9)) via Tomás Ruiz-López (@truizlop) ([RevenueCat/purchases#775](https://github.com/RevenueCat/purchases/pull/775))
* fix(ios): keep the paywall footer in place after iPad rotation ([`bd4771b`](https://github.com/RevenueCat/purchases-ios/commit/bd4771be78938c5ccd66e34235588be0a759d7ca)) via Facundo Menzella (@facumenzella) ([RevenueCat/purchases#668](https://github.com/RevenueCat/purchases/pull/668))
* fix(paywalls): prepare background video loops asynchronously ([`0a03b54`](https://github.com/RevenueCat/purchases-ios/commit/0a03b547cc91214ac7ebbf78e56e011fd0d67407)) via Jacob Rakidzich (@JZDesign) ([RevenueCat/purchases#177](https://github.com/RevenueCat/purchases/pull/177))
* fix(paywalls): prepare offer availability off the main actor ([`123b74b`](https://github.com/RevenueCat/purchases-ios/commit/123b74b4d39fcf7ac5b37d82e3add5c279893637)) via Jacob Rakidzich (@JZDesign) ([RevenueCat/purchases#176](https://github.com/RevenueCat/purchases/pull/176))
* fix(checkpoints): align identifier validation across iOS and Android ([`97d4e54`](https://github.com/RevenueCat/purchases-ios/commit/97d4e54e3cc2ad1c0696f8ff030c2fcea2b25560)) via Cesar de la Vega (@vegaro) ([RevenueCat/purchases#453](https://github.com/RevenueCat/purchases/pull/453))

### 🔄 Other Changes
* ci(ios): warn when onChangeOf ignores the new value and calls a method on self ([`feb1d8a`](https://github.com/RevenueCat/purchases-ios/commit/feb1d8aee7142a7644ae554a969ef1ab17bde9e0)) via Facundo Menzella (@facumenzella) ([RevenueCat/purchases#778](https://github.com/RevenueCat/purchases/pull/778))
* chore(ios,android): share Khepri fixture ownership with Workflows ([`a6a4254`](https://github.com/RevenueCat/purchases-ios/commit/a6a42540f995fa839fb5d9f688c50247df67b18c)) via Facundo Menzella (@facumenzella) ([RevenueCat/purchases#755](https://github.com/RevenueCat/purchases/pull/755))
* \[AUTOMATIC\] test(ios): sync audience fixtures from Khepri main ([`51b881b`](https://github.com/RevenueCat/purchases-ios/commit/51b881bca17defffeb544d8d214496bb4a39b3ff)) via revenuecat-ci-cd-bot-pr-writer\[bot\] (@revenuecat-ci-cd-bot-pr-writer\[bot\]) ([RevenueCat/purchases#275](https://github.com/RevenueCat/purchases/pull/275))
* ci(ios): retry Tuist dependency installation on CircleCI timeouts ([`ebb47a8`](https://github.com/RevenueCat/purchases-ios/commit/ebb47a8d46ccd56ca72fb5f42e4fd964a3ca9d8c)) via Rick (@rickvdl) ([RevenueCat/purchases#736](https://github.com/RevenueCat/purchases/pull/736))
* ci(ios): skip Sentry checks on regular release PRs ([`715b550`](https://github.com/RevenueCat/purchases-ios/commit/715b55058c2e54639213944e3aa5a4881803b775)) via Rick (@rickvdl) ([RevenueCat/purchases#671](https://github.com/RevenueCat/purchases/pull/671))
