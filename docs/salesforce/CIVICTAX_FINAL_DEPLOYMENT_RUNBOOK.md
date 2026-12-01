# CivicTax Final Deployment Runbook

**Release status: NO-GO.** This is a source and operator handoff only. It does
not authorize Salesforce deployment, package installation, record writes,
hosted configuration, or production secret changes.

## Release status

| Requirement | Status | Evidence / remaining work |
|---|---|---|
| Original repository and existing application preserved | **Verified** | Salesforce source is integrated under the existing `salesforce/` directory; application files remain at the repository root. |
| Namespace architecture | **Verified in source** | The business DX project is unnamespaced. The separate gateway package declares `civictaxapp`; the business REST bridge delegates gateway verification to that package. |
| Gateway authentication | **Source present; runtime not verified** | Managed-package source uses a Protected hierarchy setting, key IDs, bounded key rotation, HMAC-SHA256, timestamp checks, and nonce replay protection. Do not use the unnamespaced public legacy setting for production keys. |
| Target-org package dependency | **Blocked** | Read-only inspection found the `civictaxapp` package absent. Check-only validation failed because `CivicTaxRestResource` cannot resolve `civictaxapp.CivicTaxGatewayAuth`; install the approved existing package version only after owner approval, then revalidate. |
| Contact mapping protection | **Source change; requires org deployment** | Contact ID validation, duplicate prevention, unique field metadata, and field history are prepared. Existing org data and metadata must be checked before deployment. |
| Payment settlement | **Disabled by design** | Both settlement service entry points now reject calls outside tests until a real, verified provider is integrated. |
| Historical `SESSION_SECRET` | **Rotation required** | A non-placeholder value at commit `a91d483` is reachable from `origin/main`. Do not reuse it or rewrite history. |
| OAuth, Redis, hosting | **Blocked / unverified** | Exact credentials, origins, and persistent Redis are not configured or verified here. |
| Contact/user mappings | **Blocked** | The last read-only org check found zero Contacts and zero `CivicTax_User__c` mappings; select real Contacts and approve mappings before any write. |
| Production deployment | **NO-GO** | Requires owner approval plus the Salesforce, OAuth, gateway, Redis, hosting, identity, and smoke-test gates below. |

## Historical session-secret incident

The historical `SESSION_SECRET` exposure is an outstanding security
remediation. Rotate it in every environment where it may have been used.
Generate a new independent value locally with an approved CSPRNG/password
manager and enter it directly in the backend provider's masked secret manager.
Never reuse the exposed value or use the new session key as the HMAC key.
Do not print, commit, or send either value.

Rotation invalidates existing Express sessions. The backend derives the
AES-256-GCM key for persisted Salesforce OAuth credentials from
`SESSION_SECRET`; changing it makes prior ciphertext undecryptable. Users must
complete Salesforce OAuth authorization again, and the backend must replace
the old encrypted token record through its normal connection flow. Verify
only generic configuration health and a successful OAuth/API round trip.
Git history remains unchanged; do not rewrite or force-push it.

## Required configuration and verification

| Item | Configure at | Verify without exposing secrets |
|---|---|---|
| Salesforce External Client App | Salesforce Setup → External Client App Manager. Set the exact backend callback URL, authorization-code flow with PKCE S256, required scopes (`api`, `refresh_token`, `web`, `id`), and approved permitted-user policy. | Confirm callback/scopes in Setup and complete authorization against the intended org. Do not include Consumer Key/Secret in reports. |
| Backend Salesforce OAuth | Backend secret manager: `SF_LOGIN_URL`, `SF_CLIENT_ID`, `SF_CLIENT_SECRET`, `SF_REDIRECT_URI`, `SF_API_VERSION`. Use only the actual approved values. | Complete OAuth, refresh, and read-only API health checks; confirm expected org identity from non-secret status output. |
| Gateway keys | Package setup UI and backend secret manager: `CIVICTAX_GATEWAY_KEY_ID`, `CIVICTAX_GATEWAY_SHARED_SECRET`. | Signed `gateway-check` returns generic success; missing, invalid, expired, body-tampered, and replayed requests fail. Never log or compare values. |
| Gateway package permissions | Assign the package key-administrator permission only to the approved setup administrator; keep the package's setting inaccessible outside its namespace. | Inspect assignment and package status; confirm ordinary users cannot provision keys or read configuration. |
| Redis-backed sessions | Provision persistent Redis with TLS and set `REDIS_URL` directly in the backend secret manager. | Confirm generic Redis readiness, session persistence across restart, expiry, and logout. Never log the connection URL. |
| Production origins and cookies | Frontend host: `VITE_USE_SALESFORCE=true`, `VITE_API_BASE_URL=<actual backend HTTPS origin>`. Backend host: exact `FRONTEND_URL`/`FRONTEND_URLS`, production mode, and secure cookie settings. | Verify only the actual frontend origins receive credentialed CORS; cookies are HTTPS-only and use the required cross-origin SameSite policy. No wildcard origins. |
| Identity mappings | Authorized Salesforce administrator selects/creates real Contacts and approves existing CivicTax IDs, roles, and statuses. | Review the private CSV and dry-run output; confirm Contact IDs exist and are unique. Never invent IDs or create demo production identities. |
| Payment provider | Keep settlement disabled until a real provider, signed webhook verification, idempotency, replay defense, and reconciliation are implemented and approved. | Confirm service calls fail closed and no simulated payment is represented as a successful real settlement. |

## Salesforce and mapping sequence

1. Confirm the approved org, Dev Hub, namespace registration, and package
   linkage. Keep the existing unnamespaced business project and
   `civictaxapp` gateway package; do not register or substitute a namespace.
2. Run check-only validation from the repository root:

   ```powershell
   sf project deploy validate --source-dir salesforce/force-app --target-org <org-alias> --test-level RunLocalTests --wait 120
   ```

   The current target lacks the package dependency, so this validation is
   expected to fail until the owner approves installation of the existing
   package version in an approved non-production org. Follow
   `salesforce/gateway-package/INSTALLATION.md`; do not create an org or
   duplicate package version.
3. After explicit owner approval, deploy the reviewed Salesforce metadata and
   install the validated gateway package. Verify the trigger is active, the
   Contact ID field is unique, and mapping fields have history enabled.
4. Assign the package administrator permission only to the approved setup
   administrator. Provision a newly generated key directly through the
   package UI and backend secret manager; never use the public legacy setting.
5. Create or select real Contacts and approve each stable CivicTax identity,
   role, and active/inactive status. Keep the CSV outside source control.
6. Run a dry run:

   ```powershell
   .\salesforce\scripts\validate-civictax-mappings.ps1 -CsvPath <private-mapping-csv> -TargetOrg <org-alias> -ExpectedOrgId <approved-18-character-org-id>
   ```

   Resolve all conflicts and verify every row. A separate owner-approved
   execution requires the script's exact org-specific confirmation string
   and the deployed active trigger plus unique Contact field. The script
   rejects production orgs; production mapping requires a separately approved
   Salesforce procedure.
7. Configure OAuth, persistent Redis, backend/frontend origins, cookies, and
   secret-manager values. Keep all secrets out of frontend variables,
   terminal output, logs, and source control.
8. Run smoke checks using approved non-production records first: frontend
   routes and refresh; credentialed CORS and secure cookies; login/session
   persistence/logout; OAuth callback and token refresh; signed gateway
   success and failure cases; mapped Contact ownership; citizen and officer
   access; and payment settlement remaining disabled.

## Rollback and approval boundaries

- Validation is non-deploying. If validation or deployment fails, stop and
  inspect its result; do not delete data or metadata as a shortcut.
- Roll back frontend/backend releases through their hosting controls while
  keeping gateway authentication fail-closed. Never fall back to the public
  plaintext setting or re-enable simulated settlement.
- If key verification fails, block gateway calls and correct the two secret
  stores through their approved interfaces. Do not print or compare key
  values.
- Mapping rollback is an audited correction/deactivation of only approved
  mapping rows; never delete Contacts or unrelated records.
- Owner approval is required for live metadata deployment/package install,
  key provisioning/rotation, permission assignment, hosted secrets and
  Redis, Contact/mapping writes, production smoke tests, and any production
  release.
