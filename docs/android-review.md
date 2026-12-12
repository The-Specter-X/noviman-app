# Noviman Android architecture review

Reviewed against the Go API for the 0.4.0 preview. The client stays in Flutter and Dart. The ordering below puts account isolation, purchases and reader continuity ahead of framework changes.

## Decisions for this release

Keep Riverpod for dependency injection and settings, GoRouter for navigation, Dio for HTTPS, sqflite for small durable records and secure storage for the device credential. These components already support the online reading model. A second state framework or database migration would increase upgrade risk without solving the observed failures. Use explicit Dart types for flows with different failure states. Reserve code generation for schemas with demonstrated maintenance cost.

| Responsibility | Owner | Rule |
| --- | --- | --- |
| Identity and API clients | [Session](../lib/session.dart), [Api](../lib/api.dart) | Scope each session to its origin. Rebuild routes on account change. Only the current authenticated API can expire the session. |
| Search and pagination | [CatalogController](../lib/catalog_controller.dart) | One query owns the visible list. Cancel superseded work, ignore late replies, deduplicate by book ID and preserve the shelf if a refresh fails. |
| Chapter admission | [ReadingRepository](../lib/reading_repository.dart) | Require an online response for the exact translation. Read local preferences after admission. Prepare the replacement before giving up the open chapter. |
| Reader position | [ChapterReader](../lib/reader.dart), [LocalStore](../lib/local_store.dart) | Store a UTF-16 paragraph and column for text or a panel ID for comics. A percentage is a fallback across revisions. Opening records the exact translation as read. |
| Synchronization | [ForegroundSync](../lib/sync.dart), [SyncQueue](../lib/sync_queue.dart) | Only signed-in bookmark and progress edits enter the queue. SQLite owns pending edits. Acknowledgements check the edit sequence before clearing a row. |
| Image lifetimes | [CoverCache](../lib/cover_cache.dart), [ComicSession](../lib/comic_session.dart) | Public SVG covers share a bounded cache. Private panels live in temporary per-open directories. Signed media requests use a separate client without account headers or redirects. |
| Spending | [Wallet unlock](../lib/wallet_unlock.dart) | Require a server quote and entitlement result. Never queue spending for reconnection. Automatic purchase applies only to explicit next-chapter navigation when enabled. |
| Visual design | [Palettes](../lib/design.dart), [Appearance](../lib/appearance.dart) | Six palettes share roles for surfaces, foregrounds, outlines and actions. Device-wide SQLite selection survives sign-out and normal upgrades. |

## Failures addressed

- A browser can send a percentage with revision zero. Sending zero back from Android causes Go to reject the update. The reader now resolves the fraction against the admitted revision and commits the current position with the open. A 50% mark on a three-panel chapter maps to the middle panel's actual ID.
- A hidden translation or invalid preference could block the rest of the sync queue. A 403, 404, 410 or 422 now defers that edit for 15 minutes in memory. An edit with a newer sequence is eligible immediately. Reopening the app or a later foreground sync retries pending rows. Transport failures still use backoff. A failed transfer cannot silently complete a purchase.
- Late catalog and chapter-jump replies could replace newer choices. Search now cancels prior work. Chapter jumps validate the current request and open generation. A failed switch leaves the existing reader available.
- Invalid credential data could strand startup. A malformed record is removed. A signed 401 returns to the guest catalog with a sign-in prompt. Incorrect login, an entitlement denial or an expired external image link do not log out a different account.
- A local storage failure could prevent a successful online read. A failed local read now uses defaults with a warning. A save error during disposal no longer attempts to update a closed reader.
- Persian and Arabic digits now work for jump and minimum-chapter filters. Comments stay physically left. The footer adapts to larger fonts and the progress indicator updates independently of the novel text.
- The comic client now applies the Go import limits of 2,000 panels, 1,080 by 1,600 pixels and 8 MiB per panel. It validates panel identity and dimensions before publishing a temporary file. Only the first panel is decoded for admission. Failed partial transfers are removed.

## Prioritized follow-up

### 1. Protect accounts across a database reset

The current local owner key combines origin and integer user ID. Rebuilding the database under the same hostname can reuse an ID and attach old device history to a different account. This is most relevant while repeatedly reseeding a preview server.

Have Go issue an immutable account UUID plus a dataset identifier that changes on a fresh install and survives a normal backup restore. Include them in the authenticated session response. On Android bind pending edits, history, restoration and preferences to that identity. On the first migration quarantine ambiguous rows until the account association can be established. Test a new account with the same numeric ID on the same origin. It must see zero previous rows and send zero previous edits. Keep the existing SQLite migration chain for users updating against an unchanged database.

### 2. Make external checkout recoverable before enabling real payments

The server owns entitlements and wallet entries. The browser checkout path keeps the last order in memory. Android can kill the app while the browser is in front. Persist the opaque operation ID and owner before sending the order, then reconcile status on login or resume. An ambiguous timeout should trigger a status lookup. Only an explicit fresh user action should create another order. Test process death, repeated callbacks, insufficient balance, a lost success response, and an account change during checkout. Keep payment provider secrets on Go.

### 3. Split the remaining shared screen by feature

[FeaturePage](../lib/features.dart) still combines ticket threads, notifications, wallet, group posts, lists and discussions using paths and dynamic maps. Extract ticket and wallet repositories first. Give each a typed response, a controller for loading and mutation, and a view that only renders its state. Keep shared paging controls small. Test late responses after a refresh, a duplicate ticket submission, and revocation while comments are visible. Move the remaining detail bookmark and navigation coordination out of [DetailScreen](../lib/detail.dart) after those contracts settle.

### 4. Bound total comic traffic and profile older phones

An open chapter currently continues filling missing panels while foregrounded. A per-panel cap alone allows a large total. First measure panel sizes, bytes consumed before early exit, peak memory, frame times and temporary disk use on a low-memory phone. Then prioritize the current page and a short look-ahead window, with a byte budget and prompt cancellation. Preserve already received panels for the open chapter. Surface any tradeoff in how much a reader can finish after a connection loss. Do not fetch the next paid chapter speculatively.

For novels, profile a long Persian chapter with mixed emoji, selection and text resizing before replacing the single paragraph layout. If it misses frame targets, switch to lazy paragraph blocks that retain the same paragraph and column anchors. For covers, measure directory traversal on cold loads before introducing a persistent cache index. Record timing and byte counts without titles, tokens, signed URLs or comment bodies.

### 5. Clarify multi-device conflicts and release identity

Go keeps a high-water percentage and versioned device anchors. Browser percentages are approximate and can coexist with a more precise older device anchor. Define separate fields for the latest resume position, furthest progress and the read flag across web and Android. Test two devices with delayed uploads and browser activity. A jump backward should change the resume location while retaining furthest progress.

Keep a stable, backed-up signing identity before inviting long-term testers. The upgrade workflow signs both fixtures with a single temporary identity. It exercises data migration but does not establish that a previous separately signed phone preview can accept a new APK. Verify the certificate on every distributed update.

## Verification and limits

Run the commands in [the README](../README.md). [Reliability tests](../test/reliability_test.dart) cover cancellation, duplicate pages, malformed sessions, signed 401 versus 403, sync isolation, web percentages, storage failure, digits, contrast and large Persian text. [Media tests](../test/sync_media_test.dart) exercise expired links, isolated credentials, invalid images, transfer retries and cleanup. The signed-link tests use controlled responses. A real Parspack origin, physical-device battery life, external payment processing and a full accessibility audit require separate validation.

Design references include Flutter's [architecture recommendations](https://docs.flutter.dev/app-architecture/recommendations) and [accessibility checklist](https://docs.flutter.dev/ui/accessibility). The palette test checks foreground colors on both main surfaces. It cannot certify every image overlay, disabled state or screen-reader flow.
