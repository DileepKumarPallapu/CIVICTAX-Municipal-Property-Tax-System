# Secure Salesforce Gateway Setup

## Status

Production is **NO-GO**. This guide describes the existing managed-package
design in this repository; it does not authorize deployment, package
installation, secret provisioning, permission assignment, or production data
changes.

## Supported architecture

- The CivicTax business application remains unnamespaced in
  `salesforce/force-app`.
- Gateway key handling belongs to the separate `civictaxapp` managed package
  in `salesforce/gateway-package`. The unnamespaced REST bridge delegates
  signature verification to the namespaced package.
- The package uses a **Protected hierarchy custom setting** for its active
  key ID/secret and optional previous key pair. Protected visibility isolates
  the setting from subscriber-namespace Apex/API access; it is not encryption
  at rest, and Salesforce/org administrators remain trusted principals.
- The package provisioning controller and `CivicTax Gateway Key Setup` UI
  provide write-only key provisioning. Assign the
  `CivicTax_Gateway_Key_Administrator` permission set only to the approved,
  tightly controlled setup administrator. Do not expose a read endpoint or
  store a production key in the unnamespaced public legacy setting.
- The package replay ledger is a Private custom object containing only a
  digest of the key ID, user ID, and nonce plus its expiry. Schedule
  `CivicTaxGatewayNonceCleanup` daily after package installation.

Do not introduce a separate unnamespaced encrypted custom-object secret store.
It is not the package's security boundary and does not replace the protected
namespaced setting.

## Signed request contract

The backend sends `X-CivicTax-Key-Id`, `X-CivicTax-Nonce`,
`X-CivicTax-User-Id`, `X-CivicTax-Timestamp`, and `X-CivicTax-Signature`.
Both sides sign the UTF-8 bytes of these newline-separated values:

1. Unix timestamp in seconds.
2. Key ID.
3. 256-bit random nonce, base64url encoded.
4. Authenticated CivicTax user ID.
5. Uppercase HTTP method.
6. Endpoint path without `/services/apexrest/civictax/v1/`.
7. Exact request-body text (empty when there is no body).

The signature is HMAC-SHA256 encoded as lowercase hexadecimal. Salesforce
rejects timestamps outside the five-minute window, invalid signatures,
unknown/expired key IDs, and replayed nonces. The backend and package tests
contain a cross-language fixed vector; a source test pass is not proof of a
live configured handshake.

## Controlled cutover

1. **Confirm the target and namespace.** Inspect the intended org and Dev Hub
   with `sf org list --all --json`; confirm the business DX project is
   unnamespaced and the existing registered namespace/Dev Hub linkage is
   correct. Do not register or substitute a namespace.
2. **Validate without deployment.** From the repository root, validate the
   unnamespaced business source:

   ```powershell
   sf project deploy validate --source-dir salesforce/force-app --target-org <org-alias> --test-level RunLocalTests --wait 120
   ```

   Follow `salesforce/gateway-package/INSTALLATION.md` and its package
   preflight for package-specific validation. Use the existing package and
   version; do not create a duplicate.
3. **Test in an existing, approved non-production org first.** Do not create a
   Salesforce org. Install the existing package version there. Confirm the
   installed namespace is `civictaxapp`, the
   hierarchy setting is Protected, the nonce object is Private, and the
   unnamespaced REST bridge compiles and delegates to the package. Verify
   invalid, expired, replayed, and body-tampered requests fail closed.
4. **Deploy/install only after owner approval.** Deploy business metadata and
   install the validated package using the approved Salesforce release
   procedure. Do not treat source validation as deployment or runtime proof.
5. **Grant setup access narrowly.** Assign the package's key-administrator
   permission set only to the approved setup administrator. Do not grant
   direct access to the Protected setting or replay ledger. Verify the
   assignment and remove temporary setup access after provisioning.
6. **Provision a new key directly in approved secret stores.** Generate at
   least 32 cryptographically random bytes and a separate non-secret key ID.
   Enter the pair into the package's `CivicTax Gateway Key Setup` UI and
   directly into the backend host's secret manager as
   `CIVICTAX_GATEWAY_SHARED_SECRET` and `CIVICTAX_GATEWAY_KEY_ID`. Never put
   key material in source, shell arguments/history, Execute Anonymous,
   reports, logs, or chat. Do not query or print stored secret fields.
7. **Verify without exposing values.** Use the backend's signed
   `GET /api/salesforce/proxy/gateway-check` with an approved mapped test
   identity. A generic HTTP 200 confirms the request was accepted and the
   identity mapping resolved; it does not reveal either key. HTTP 401,
   configuration errors, or an unexpected payload are blockers. Confirm the
   response/logs contain no key, signature, nonce, token, or identity.
8. **Exercise fail-closed behavior.** In a non-production environment, test
   missing configuration, invalid signature, timestamp expiry, body
   tampering, unknown key ID, and nonce replay. Every case must be rejected;
   never add a fallback to the public setting.
9. **Rotate with bounded overlap.** Provision a new active pair and the old
   pair as previous for no more than the package's supported 24-hour window.
   Update all backend instances, verify the signed check, then remove the
   previous pair. For suspected compromise, revoke immediately without
   overlap.

## Verified and outstanding

| Gate | State |
|---|---|
| Existing unnamespaced business project and separate `civictaxapp` package source | Verified in repository |
| Package auth, protected setting, provisioning path, nonce replay guard, and cleanup source | Source present; check-only/runtime status must be confirmed for the target |
| Legacy unnamespaced public setting | Treat as plaintext and non-production; never provision a production key there |
| Package installed and bridge verified in the target org | Blocked in the inspected target: package absent; requires approved installation and runtime verification |
| Key IDs/secrets and administrator assignment | Requires owner configuration and approval |
| Signed health check and negative request tests | Requires runtime verification after approved setup |

No key was read, compared, generated, or configured by this change. See
`docs/GATEWAY_SECRET_MIGRATION.md` and
`salesforce/gateway-package/INSTALLATION.md` for the package migration and
operator details.
