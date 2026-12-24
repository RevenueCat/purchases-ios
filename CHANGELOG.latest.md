## RevenueCat SDK
### 🐞 Bugfixes
* fix(ios): keep the paywall lookup deadline working during a config write ([`bf3ea62`](https://github.com/RevenueCat/purchases-ios/commit/bf3ea62da83f32429fa04363e364f1358170edb7)) via Monika Mateska (@MonikaMateska) ([RevenueCat/purchases#685](https://github.com/RevenueCat/purchases/pull/685))
* fix(ios): preload newly available paywalls after a config refresh ([`397c57c`](https://github.com/RevenueCat/purchases-ios/commit/397c57c090d3e2484b36046a937c5c835827640d)) via Monika Mateska (@MonikaMateska) ([RevenueCat/purchases#582](https://github.com/RevenueCat/purchases/pull/582))
* fix(ios): refresh missing workflows without delaying offerings ([`25f79ca`](https://github.com/RevenueCat/purchases-ios/commit/25f79cace26bbde1e401a0e0d1712012193229fd)) via Monika Mateska (@MonikaMateska) ([RevenueCat/purchases#581](https://github.com/RevenueCat/purchases/pull/581))

## RevenueCatUI SDK
### 🐞 Bugfixes
* fix(ios): wait for an in-flight config refresh when presenting a missing paywall ([`6a61c21`](https://github.com/RevenueCat/purchases-ios/commit/6a61c21bce899165111af2d114aaa621dfffb8be)) via Monika Mateska (@MonikaMateska) ([RevenueCat/purchases#580](https://github.com/RevenueCat/purchases/pull/580))

### 🔄 Other Changes
* fix(iam): don't name the customer in hosted checkout requests ([`8e4db53`](https://github.com/RevenueCat/purchases-ios/commit/8e4db53ae8fc54f0eea6dc7db0ee244990b5bfc4)) via Dave DeLong (@davedelong) ([RevenueCat/purchases#593](https://github.com/RevenueCat/purchases/pull/593))
* ci(ios): install Tuist packages from the committed Package.resolved ([`d9077b5`](https://github.com/RevenueCat/purchases-ios/commit/d9077b542f260bfc1557b4ecebeafbb95343a82a)) via Álvaro Brey (@AlvaroBrey) ([RevenueCat/purchases#669](https://github.com/RevenueCat/purchases/pull/669))
* refactor(ios): unify automatic checkpoint triggers ([`59386bb`](https://github.com/RevenueCat/purchases-ios/commit/59386bb6fdf330b81e76ce9a0f8c7b73e78d8d5e)) via Takeichi Kanzaki Cabrera (@tkanzakic) ([RevenueCat/purchases#579](https://github.com/RevenueCat/purchases/pull/579))
* fix(ios): resolve SwiftPM warnings for RevenueCatUI test resources ([`1969a6f`](https://github.com/RevenueCat/purchases-ios/commit/1969a6f0cb9451b1966476bf8432cba75a192f7c)) via Rick (@rickvdl) ([RevenueCat/purchases#677](https://github.com/RevenueCat/purchases/pull/677))
* refactor(ios): extract the paywall dismissal coordinator ([`83eb6c8`](https://github.com/RevenueCat/purchases-ios/commit/83eb6c86229330fd9a1567ad53ecdaf00fab33a3)) via Takeichi Kanzaki Cabrera (@tkanzakic) ([RevenueCat/purchases#570](https://github.com/RevenueCat/purchases/pull/570))
* ci(ios): build Swift packages from the committed Package.resolved ([`e6db972`](https://github.com/RevenueCat/purchases-ios/commit/e6db972468976a326b68f85df46fbbebb48d3e72)) via Álvaro Brey (@AlvaroBrey) ([RevenueCat/purchases#659](https://github.com/RevenueCat/purchases/pull/659))
