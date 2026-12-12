# Architecture and integration contract

## Boundaries

- `ios/`: XcodeGen project; native SwiftUI app with a local `BorcuhaCore` Swift package. Core owns DTOs, networking, secure sessions and repositories. App owns feature UI and platform services.
- `server/`: TypeScript, Fastify, PostgreSQL, explicit SQL migrations. Routes grouped by feature, validated input, typed errors. No global fetch-all database endpoint.
- `server/admin/`: small server-hosted super-admin web app; no ordinary role web client. Shared API authorization enforces super-admin access.
- `deploy/`: repeatable Linux deployment, systemd, nginx/TLS, backups and operating instructions. No secrets committed.
- The server owns account, club and coaching records. Read caches are per-account and cleared on logout. Writes are acknowledged after the server commits. Round timers run locally, and Apple Health owns the underlying activity measurements.

## Native implementation

Swift 6 strict concurrency, Observation for main-actor screen/session state, Foundation URLSession in an actor, cancellation-aware async calls, Keychain refresh token storage. A single refresh task handles concurrent 401 responses. Network JSON dates remain ISO strings in DTOs and are formatted by UI helpers, avoiding mixed DATE/TIMESTAMPTZ decoder ambiguity. Money is integer minor currency units. Dependency injection through initializers. No force-unwrapped network fields and no production demo fallback.

Root app entry uses `AppModel` (UI owned) + `BorcuhaClient` (Core owned). Core public API contract must be published before UI coding depends on it. Core target builds and tests independently on macOS, with iOS minimum 18.

The root is driven by the session state. Startup and restoration share the system launch artwork while the client checks its Keychain credential. The signed-out state presents the email/password form. A transient failure preserves the credential and offers retry or manual sign-in. A confirmed account opens Home in its selected role. Foreground activation joins an outstanding startup check. Once the account is confirmed, returning to the app preserves the current screen. An explicit sign-in or account-action link supersedes an older restore. The round timer’s presentation belongs to the authenticated navigation tree and is scoped to the current account.

The athlete’s activity controller reads `stepCount` and `distanceWalkingRunning` through HealthKit after an explicit opt-in. Home, Progress and the seven-day view share this account's controller and in-flight read. The per-account preference uses a device-only Keychain item. Daily totals live in memory while the activity is visible. The controller clears them when the last viewer leaves, the app enters the background, or the account or role changes. Calendar-day boundaries use the current time zone, and either metric can be missing independently. [Apple HealthKit authorization](https://developer.apple.com/documentation/healthkit/authorizing-access-to-health-data)

Coaches own a two-level category tree. Materials reference category IDs and keep a readable path for older clients. Every athlete query scopes videos to active coaching relationships and group memberships, including queries for category names and the single video used for playback. Matori opens YouTube and VK in their official WebKit players after the fresh single-material read.

A practice belongs to a group and a calendar date in the configured business time zone. Saving its ordered video IDs requires ownership and existing access for that group. The athlete's Home resolves current membership and video visibility on every read.

The worker refreshes each tournament calendar on a six-hour schedule separately from email and push delivery. Each source has its own stored events, timestamp, retry schedule and lease. The API reads PostgreSQL while the remote calendar is slow or unavailable. The date range uses the published local calendar dates. The app displays a link to the organizer or official event guide.

## Wire conventions

Base URL `/api/v1`. JSON camelCase. IDs UUID strings. Arrays are `{ "items": [...] }`. Single mutations return the resulting object. Empty success `{ "ok": true }`. Errors `{ "error": { "code": "...", "message": "Russian actionable message" } }`. Auth uses `Authorization: Bearer ...`; no role supplied by the client grants privileges. All paths below are relative to base URL.

Session response: `{accessToken, refreshToken, user}`. Registration returns `{verificationRequired:true,email,registrationAttempt}` without auth tokens. Account: `{id,email,name,phone?,isCoach,isSuperadmin,preferredRole,verifiedAt?,createdAt}`. Preferred role: `athlete|coach`; user always has athlete capability, coach mode is enabled explicitly. UI stores selected role independently and sends `role=coach|athlete` for role-specific list requests; server checks permission.

## DTOs (public Swift names)

- `Account`: account fields above, all dates String.
- `CoachConnection`: `id,coachId,coachName,clubName?,createdAt`.
- `TrainingGroup`: `id,coachId,name,sport,location,scheduleText,memberCount`.
- `AthleteSummary`: `id,name,email,phone?,groupIds:[String],weight?,rank?,sport?` (`id` is athlete account ID).
- `TrainingSession`: `id,groupId,groupName,coachId,coachName,sport,startsAt,endsAt,location,status,attendanceCount,isPresent` (status `scheduled|cancelled`; isPresent is current athlete).
- `AttendanceMember`: `athleteId,name,present,remainingVisits?`.
- `Membership`: `id,athleteId,athleteName,coachId,coachName,groupId?,title,type,priceMinor,currency,startsOn,endsOn?,visitsTotal?,visitsRemaining?,status` (type `period|visits`; currency RUB; startsOn/endsOn date-only).
- `Payment`: `id,membershipId,athleteId,athleteName,amountMinor,currency,paidAt,note`.
- `TrainingMaterial`: `id,coachId,coachName,title,url,category,categoryId?,groupIds:[String],createdAt`.
- `MaterialCategory`: `id,coachId,coachName,name,parentId?,position`.
- `GroupPractice`: `groupId,groupName,coachId,coachName,date,materials`.
- `Announcement`: `id,coachId,coachName,title,body,groupIds:[String],createdAt,readAt?`.
- `ProgressEntry`: `id,kind,value,sport?,occurredOn,note,createdAt` (kind `weight|rank|achievement`; value String, numeric string for weight).
- `Invitation`: `code,expiresAt,coachName,groupId?`.
- `AttendanceQR`: `token,expiresAt`.

DTOs must allow optional extra fields. Backend must return all non-optional fields consistently. Public Core methods return DTO values; input structs Codable/Sendable where useful.

## API endpoints

Auth:
- POST `/auth/register` `{email,password,name,isCoach}` -> `{verificationRequired:true,email,registrationAttempt}`; password >= 10; email normalized. Each pending link activates precisely the credentials associated with its registration attempt. The first successful verification invalidates all other attempts. Registering an already verified email returns the same response shape and leaves that account untouched.
- POST `/auth/login` `{email,password}` -> session, verified only.
- POST `/auth/refresh` `{refreshToken}` -> rotated session.
- POST `/auth/logout` `{refreshToken}` -> ok (revokes session).
- POST `/auth/verify` `{token,registrationAttempt?,password?}` -> `{ok:true,email}`, single-use. The current attempt nonce or the password chosen for that exact link proves possession. Missing proof returns 428 `VERIFICATION_PROOF_REQUIRED`. Mismatched nonce or password returns 403 `VERIFICATION_ATTEMPT_MISMATCH` or `INVALID_VERIFICATION_PASSWORD`. These errors leave the link unconsumed.
- POST `/auth/resend-verification` `{email,registrationAttempt?}` -> generic ok. A matching unexpired registration attempt reissues its own link and invalidates the previous link. Start a fresh registration when the attempt nonce is unavailable.
- POST `/auth/forgot-password` `{email}` -> generic ok.
- POST `/auth/reset-password` `{token,password}` -> ok; revoke prior sessions.
- GET `/me` -> Account. PATCH `/me` `{name?,phone?,isCoach?,preferredRole?}` -> Account; role cannot become super-admin.
- DELETE `/me` -> ok; reauthentication password required, protect ledger and dependent records through anonymization/tombstone policy.

Connections/groups:
- GET `/connections` -> CoachConnection[] current athlete.
- DELETE `/connections/:coachId` -> ok; revokes group membership, preserves independent account/history.
- POST `/invitations` `{groupId?}` -> Invitation, coach only, random token stored hashed, revocable/expiry.
- POST `/connections/join` `{code}` -> CoachConnection; does not accept a spoofed athleteId.
- GET `/groups?role=...` -> TrainingGroup[]. POST `/groups` `{name,sport,location,scheduleText}` -> TrainingGroup.
- PATCH `/groups/:id` same optional -> TrainingGroup; DELETE -> ok (archive, history preserved).
- GET `/athletes?groupId=...` -> AthleteSummary[], coach scoped.
- PUT `/groups/:id/members/:athleteId` -> ok; only an already connected athlete.
- DELETE same -> ok.

Classes/attendance:
- GET `/sessions?role=...&from=ISO&to=ISO` -> TrainingSession[], bounded date range (default near-term).
- POST `/sessions` `{groupId,startsAt,endsAt,location}` -> TrainingSession.
- PATCH `/sessions/:id` `{startsAt?,endsAt?,location?,status?}` -> TrainingSession.
- GET `/sessions/:id/attendance` -> AttendanceMember[], owning coach only.
- PUT `/sessions/:id/attendance/:athleteId` `{present}` -> AttendanceMember.
- POST `/sessions/:id/qr` -> AttendanceQR, owning coach only; short-lived signed token.
- POST `/attendance/check-in` `{token}` -> `{ok:true,sessionId}`; verified member only.

Finance:
- GET `/memberships?role=...` -> Membership[]. GET `/payments?role=...` -> Payment[].
- POST `/memberships` `{athleteId,groupId?,title,type,priceMinor,startsOn,endsOn?,visitsTotal?,paymentAmountMinor,paidAt?,note?}` -> Membership. Require `Idempotency-Key` UUID. Create membership + manual receipt atomically. Type dictates relevant fields. Connected athlete only, server derives coach.
- POST `/payments` `{membershipId,amountMinor,paidAt,note}` -> Payment, Idempotency-Key required; scoped owning coach.
- No online charging or payment provider.

Content:
- GET `/materials?role=...` lists visible materials. GET `/materials/:id?role=...` resolves one visible video. POST and PATCH accept `title,url,categoryId,groupIds` and support the legacy text `category`. An empty group list targets all active connected athletes. The coach must own every selected group.
- GET `/material-categories?role=...` lists visible categories. Coaches can POST a category, PATCH its name, PUT a sibling list to `/material-categories/order`, or DELETE a category. Removing a category retains its videos.
- GET `/practice?role=...&date=YYYY-MM-DD&groupId=...` defaults to today. PUT `/groups/:id/practice/:date` replaces the group's ordered `materialIds` in one transaction. An empty array clears the selection.
- GET `/tournaments` returns the authenticated calendar `{items,sources}`. Each event includes sports, start and optional end dates, an official HTTPS URL and the published location when available. Per-source status includes the last successful refresh time and whether it is stale.
- GET `/tournaments/:id` returns `{event,facts,registrationURL}` for a current calendar event. The client passes the opaque event ID from the calendar response. Facts are short, source-backed label and value pairs. The optional HTTPS link opens registration when the source provides it. The calendar screen uses native navigation to present these details.
- Events may contain `posterURL` and `posterThumbnailURL`. The former selects the best published rendition of the event artwork, and the latter is an optional smaller rendition for the feed. A list card fills its fixed banner using a centered crop. The detail screen starts loading the original immediately, displays the entire poster, and shares the decoded image with its full-screen viewer. The zoom limit uses the bitmap dimensions and display scale.
- For Shaka Sports the worker caches each published rendition by event and source URL. The public route `/tournaments/:id/poster/:version` serves the matching raster with an ETag. While an original is still being cached, the API can return the organizer's original alongside a cached thumbnail. ACBJJ publishes separate widths in its event artwork's `srcset`.
- GET `/announcements?role=...` -> Announcement[]. POST `/announcements` `{title,body,groupIds}` -> Announcement. DELETE `/announcements/:id` -> ok. POST `/announcements/:id/read` -> ok.
- GET `/progress` -> ProgressEntry[]. POST `/progress` `{kind,value,sport?,occurredOn,note}` -> ProgressEntry. DELETE `/progress/:id` -> ok. Athlete-owned, no implicit coach-wide access to all private progress.
- PUT `/devices` `{token,environment}` -> ok, APNs registration with account binding; DELETE `/devices/:token` -> ok.
- GET/PATCH `/notification-settings` -> `{announcements,schedule,payments}`.

Admin:
- Explicit super-admin grant via deployment CLI to a verified account, never public signup.
- `/admin/summary`, `/admin/users` paginated/search, `/admin/users/:id` disable/enable, `/admin/audit` paginated. Web session uses secure HttpOnly cookie/CSRF protection; no credentials in localStorage. Admin UI must manage real data.
- `GET /admin/clubs` paginates clubs (id, name, city, archivedAt, coachCount). `POST /admin/clubs` creates a club. `PATCH /admin/clubs/:id` updates name/city. `DELETE /admin/clubs/:id` archives the club.
- `GET /admin/clubs/:id/coaches` paginates assigned coaches. `PUT /admin/clubs/:id/coaches` with `{email}` assigns or moves an active verified coach. `DELETE /admin/clubs/:id/coaches/:coachId` removes the assignment. Club and assignment mutations enter the owner audit log. A coach has at most one optional affiliation. Archive preserves business records and hides `CoachConnection.clubName` on native endpoints. Affiliation does not grant access to users, teams, finance, or other clubs.

## Critical invariants

- Auth identity and coach/athlete relationship are independent. Ownership filters are in SQL, not just UI.
- Unique `(session_id,athlete_id)` attendance. Transaction + row locking on visit ledger and membership. Charge references exact membership, reversal refunds that one. Concurrent duplicate scans/marks do not charge twice; cancellation refunds charged attendance. Do not select a different plan when reversing.
- Class-scoped signed QR contains no credential and expires within a few minutes. Deny nonmembers, cancelled classes, self-coaching, unauthorized groups, expired tokens.
- Prefer active group-specific visit plan over generic coach plan; period plan covers date before considering visits. If no eligible subscription, attendance remains recordable with an explicit uncharged state. No negative balance.
- Email tokens and refresh tokens are random, hashed at rest, expiring, single-use/rotated. No reversible password storage, no hardcoded prod secrets.
- Material/announcement groups enforce authorization on every read. Revoked connections no longer grant content access.
- All account/role/connection-specific caches are cleared or re-keyed on changes. Logout clears credentials and data.
- Integration tests exercise cross-coach isolation, unverified login, invitations, concurrency and attendance reversal, financial idempotency, and content scope.

## Delivery state

The production API uses trusted HTTPS on the VDS IP address while a permanent API domain is pending. Production SMTP sends from `hello@iborcuha.ru`. The live smoke test verified queueing, email delivery, verification, login, and deletion of the temporary account. [Mail setup and verification](MAIL_SETUP.md)

Matori uses the existing App Store Connect record and bundle identifier `ru.iborcuha.app`. Apple processed iOS 1.0 (3) for distribution. The build is attached to App Store version 1.0 and to the owner's internal TestFlight group. Distribution signing includes the production push entitlement. The VDS worker has a dedicated production key for the app's APNs topic. Physical iPhone push delivery remains to be verified. Sandbox delivery requires a separate key. [TestFlight and APNs](TESTFLIGHT.md)

Report delivery and configuration failures accurately. Enable the development mail sink only in an explicit development or test environment and keep verification tokens off public production endpoints.
