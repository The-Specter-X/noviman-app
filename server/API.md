# Noviman mobile API

Install the Composer path package in the website and run the additive migrations. The app and the browser use the same Noviman accounts. Numeric novel, chapter, group and translation IDs refer to different records. A purchase grants one translation, including subsequent revisions of it. All API paths below start at `/api/v1`. The browser confirmation routes live under `/mobile/checkout`.

Read endpoints use GET. Lists return `data` (array) and `more` (boolean) with one-based `page`. A supplied device credential must be a valid Sanctum bearer token, including on public routes. JSON responses with private or session data carry a private, no-store policy. Send the token solely to the configured API. Normal failures are 401 for invalid sessions, 403 for access, 404 for unavailable objects, 409 for conflicts, 422 for invalid input, 429 for throttling and 503 for unavailable services.

| Route | Contract |
| --- | --- |
| `POST session`, `DELETE session` | Login accepts `login` and `password`. Returns account ID, username and the device token. Logout revokes that token. Existing tokens expire after 30 days. Password changes invalidate them. An administrator can revoke a lost device by deleting its Sanctum token. |
| `POST register`, `POST recovery` | Registration uses username, email, password and password_confirmation. Recovery accepts an email and returns a generic response. First-party email links finish verification and reset. |
| `GET/PUT account`, `POST account/verification` | Own profile, verification and wallet balance. Updates require current_password and an explicit phone or password action. A password change revokes device sessions. Email-address changes use the website’s signed verification flow. |
| `novels`, `filters`, `rankings`, `releases` | Catalog metadata, filter options, website ranking metrics and latest group-specific releases. Catalog supports q, sort, group, genre[], status, min and hide. Search text is normalized by the host. |
| `groups`, `groups/{id}`, `PUT groups/{id}/follow` | Public directory, group profile and projects. An authenticated follow takes explicit boolean active. |
| `novels/{id}` | Public novel metadata for route restoration. Restored navigation refetches content before admission. |
| `novels/{id}/chapters` | Rows have id (translation), number (canonical chapter), group_id, group, title, price in coins and owned. The optional number, translation, after or before selector locates a chapter directly. |
| `translations/{id}/content?format=segments` | Reauthorizes the exact published translation. Returns id and revision, with either body (entire text) or segments (ordered integer id, width and height). Old clients still get novel text. Comic content negotiation returns 406 to an incompatible client. |
| `translations/{id}/segments/{revision}/{segment}` | Private WebP bytes. Every request rechecks publication, entitlement, translation, revision and segment. There is no persistent media URL or CDN bearer handoff. |
| `library`, `GET/PUT novels/{id}/bookmark` | Account's bookmarks. PUT sets boolean active and/or nullable group_id. GET includes the most recent opened translation when known. Device bookmark edits and the outbox share a transaction. |
| `GET/PUT translations/{id}/position` | A write includes base (server version), revision, offset, optional paragraph/column, fraction [0,1], furthest [0,100] and explicit complete. A 409 returns the winning anchor. The server still merges high-water and completion. Legacy website updates keep the anchor. |
| `GET/POST novels/{id}/discussion`, `comments/{id}/replies` | Public paged comments/reviews, scoped by optional translation. Use tab=reviews for reviews. Writes use kind, body, optional parent_id, translation_id, spoiler and a bounded multipart image. Hidden posts stay hidden. Attachments use the host’s validation and re-encoding. |
| `POST novels/{id}/rating`, `POST reactions`, `POST comments/{id}/{vote,report}` | Verified users. Score 1–10, host-configured reaction key plus type/target, vote ±1, or a report reason. A toggle is performed only on a user action. |
| `inbox`, `POST inbox/{id or all}`, `GET/POST tickets/{id?}` | Owner-scoped notifications and dismissals. List/create own support tickets, read messages or reply. Create needs subject and body. Reply needs body. |
| `wallet`, `owned` | Current integer coin balance, mode, configured packages, paged ledger, latest 20 order states, and separately paged purchased translations. |
| `POST orders`, `orders/{uuid}` | Authenticated creation takes a UUID operation, kind=topup or unlock, and item (package or translation ID). The quote is resolved on the server. Returns id, state and a ten-minute relative signed path. Status lookup is owner-scoped and safe to repeat. |

## Local browser checkout

Use the seeded disposable database. Start the host with the explicit environment setting below. Ensure configuration is not cached from another environment.

```sh
NOVIMAN_MOBILE_COMMERCE=simulator php artisan serve --host=127.0.0.1 --port=8000
```

The simulator works only under Laravel local/testing. Choose a coin package in the app and open the browser. Confirm on the hosted page, then choose success, cancellation or delay. The browser binds the quote to the initiating account, checks a mismatched signed-in web account, and requires a CSRF-protected POST. Opening the URL has no financial effect. Returning to the app refreshes server state. The wallet also lists recent operations after process death. Login never replays a purchase. Open a locked translation separately to spend coins on that group's translation.

With USB forwarding, use the same loopback origin and port for the app and the external browser. On the emulator use 10.0.2.2. Debug HTTP is limited to these development hosts. Clean up credentials, signed URLs and callback query strings in web-proxy logs. Keep PHP debug output disabled on publicly reachable deployments.

A delayed simulator success records a paid transaction without crediting it immediately. Verify it with the exact order UUID in the website checkout.

```sh
php artisan noviman:reconcile-payment ORDER_UUID
```

The host stores the account, integer coins and integer rials, quoted item, mode, merchant fingerprint and provider authority. The request and verify calls both send the stored rial amount. The provider credit and wallet entry commit in one transaction. Server-side checks include ownership, publication, current price and spendable balance at confirmation. Multiple confirmations lock the same account. Reconciliation recovers a verified-but-uncredited order. Unknown responses stay pending for review. Reconcile orders with a stored authority before telling a customer that a charge failed. A request interrupted before an authority is stored cannot credit a wallet and requires provider-side investigation. Completed purchases are final.

Sandbox and live merchant configuration belongs to the server deployment. Set `NOVIMAN_MOBILE_COMMERCE`, `NOVIMAN_CHECKOUT_ORIGIN` (HTTPS origin), `ZARINPAL_MERCHANT_ID` and `NOVIMAN_PACKAGE_RIALS` (JSON map of package IDs to positive integer rials) only in the intended environment. Isolate sandbox data and keys from real balances. The sandbox refuses production mode. The default is disabled. No application return domain or App Link is required for manual return. The production release requires the owner’s distribution URL, signing key and approved merchant pricing.

[Zarinpal checkout contract](https://www.zarinpal.com/docs/paymentGateway/connectToGateway) · [Currency](https://www.zarinpal.com/docs/paymentGateway/moreFeatures/currency) · [Sandbox](https://www.zarinpal.com/docs/paymentGateway/sandBox)

## Media and device storage

For demo artwork run `php artisan noviman:demo-comic` on a local or test database. To prepare an existing translation, place its numbered PNG, JPEG or WebP source pages in a trusted local directory and run the following on the processing host. It requires GD WebP support and access to the private Laravel disk.

```sh
php artisan noviman:import-comic TRANSLATION_ID /absolute/path/to/pages
```

The importer reads natural filename order, rejects pages larger than 16 megapixels or 32 MiB, scales to at most 1080 pixels wide, and chooses low-detail cut lines near 1600-pixel intervals. It commits the manifest and new revision after every segment is stored. A concurrent translation edit rejects the import. Existing ownership and publication rules apply to the new revision. Keep the private disk outside the web root.

The app admits the first visible segment, downloads subsequent segments sequentially, and decodes the current viewport at device width. Android may evict temporary files. Retry restores a missing segment. Reader exit and account changes release session files. A cold launch cleans abandoned sessions. Public SVG covers use a separate 8 MiB least-recently-used disk budget. The 24 sample website covers total 79,481 bytes. Clearing covers leaves credentials, settings, progress and pending changes intact. Android backup and device transfer exclude private app state.

## Acceptance checks

Run these tests on a disposable host checkout. The MariaDB suite uses a dedicated **test database** and recreates its schema. Never point PHPUnit at reader data.

```sh
vendor/bin/phpunit ../noviman-app/server/tests
DB_CONNECTION=mariadb DB_DATABASE=noviman_adapter_test DB_USERNAME=noviman_test DB_PASSWORD="$TEST_DATABASE_PASSWORD" vendor/bin/phpunit ../noviman-app/server/tests
php artisan test
php artisan view:cache
composer audit --no-dev
```

For the browser test, install Playwright with Chromium in a test workstation environment, enable the local simulator and run `node tool/hosted_checkout.cjs http://127.0.0.1:8000` from the app checkout. Optionally set CHROMIUM_PATH to an installed Chromium executable. This test performs a simulated top-up, repeats the return navigation and checks one resulting credit.

Host tests cover permitted and denied content, legacy clients, cross-account isolation, stale progress updates, community/tickets, quote changes, insufficient funds, duplicate callbacks, delayed credit, and independent MariaDB processes racing for one balance. Flutter tests cover migration, Unicode anchors, outbox recovery and interrupted reader sessions. Use Android hardware to evaluate TalkBack with Persian speech, screen lock/calls, long-chapter memory pressure, thermals and battery. The hosted simulator and mocked gateway-contract tests do not certify a merchant account.
