# StoreKit without a store

The device has no storefront, purchase history or payment service. Product lists, entitlements and
subscription statuses are empty. The event sequences finish immediately. A request for the app transaction,
a purchase or a sync reports a gap and throws. No app, product or account is registered by the runner.

Some Xcode applications link price and verification getters at launch, even on a device that never
receives a transaction. The price style carries its locale and currency. Transaction price and currency
are optional. A verification result would return the original JWS from its payload, including for the
unverified case. There is no receipt generator, signature validation or public initializer for such a payload.

Older deployment targets can inline field lookups. The signatures of the internal helpers follow the import
names, including those of CheckStore built for iOS 15. Their semantics are runner choices. The backing
value decodes the JSON representation. Missing and null fields select the caller's fallback, as does a
conversion failure. String conversion requires a JSON string. Decimal conversion accepts numbers or
strings containing a JSON number. A money field is never inferred from a device locale. The runner has
no store data against which to compare these lookups.

CheckStore registers price, currency and JWS key paths and checks the unavailable paths. It cannot exercise
getters on a real purchase. The standalone field checks use ordinary JSON and can run without StoreKit.

```sh
swiftc overlays/StoreKit/BackingValue.swift overlays/StoreKit/tests/main.swift -o build/store-fields
build/store-fields
```

Public API references include [Product.priceFormatStyle](https://developer.apple.com/documentation/storekit/product/priceformatstyle),
[Transaction.currency](https://developer.apple.com/documentation/storekit/transaction/currency) and
[VerificationResult](https://developer.apple.com/documentation/storekit/verificationresult).
