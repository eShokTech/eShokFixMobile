/// Product identity and signer pin compiled into eShokFix Mobile.
///
/// The public key is not secret. It is pinned here so the client never trusts
/// a new signing key merely because the license server returned it.
const String eShokLicenseProductCode = 'eshokfix';
const String eShokLicenseSigningKeyId = '3f2e657a6554c522';
const String eShokLicenseTrustedPublicKey =
    'HavTjwX0oZ6cc+i9U6u2oxcKnSjnTx3zW71nEjBMXTc=';

/// Loopback is for USB development using:
/// adb reverse tcp:8787 tcp:8787
///
/// Any non-loopback authority must use HTTPS; the SDK enforces this rule.
const String eShokLicenseServerUrl = String.fromEnvironment(
  'ESHOK_LICENSE_SERVER',
  defaultValue: 'http://127.0.0.1:8787',
);
