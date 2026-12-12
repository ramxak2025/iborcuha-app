# Matori

<!-- impeccable:product-schema 1 -->

## Platform

ios

## Stack

User selected native Swift. SwiftUI application, Swift 6 concurrency, iOS 18+ implementation baseline (engineering assumption). Dedicated server API and PostgreSQL; server language delegated to engineering. Web is exclusively for the owner as super-admin. No React Native, Expo, Flutter, or Android client. No web athlete/coach client.

## Users

Athletes and martial-arts coaches. One account may be both. Athletes are independent, may connect to multiple coaches, retain personal history when leaving, and join via invitation/code. Coaches own their groups and business records. The owner administers users, clubs, and the platform in a separate web panel. A coach can have one optional club affiliation. Affiliation is profile metadata and leaves athlete connections, group ownership, and finance permissions unchanged.

## Capabilities and Constraints

- The registration form asks for an athlete or coach role, name, email and password. The role and the entries can be edited together. A link sent to the entered email activates the selected role. Sign-in uses email and password. The profile editor labels phone as optional.
- Athlete tabs: Главная, Расписание, Турниры, Материалы, Прогресс.
- Coach tabs: Главная, Команда, Турниры, Финансы, Материалы.
- Profile and role switching are accessible through the Home avatar, never a sixth tab.
- Both roles share a competition calendar. Athletes can filter by sport, choose a date, and open the event in Matori. The calendar also works for an athlete who trains independently.
- No workout diary and no chat. Coach announcements to selected groups, with notifications.
- Manual payment accounting only. Memberships may be time-based or visit-based. Athlete sees receipts, expiry, and remaining visits per coach.
- Attendance is either coach-marked or athlete QR check-in. One class charges at most one visit; reversing an attendance returns the visit. QR is bound to the class and access is checked on the server.
- Athlete progress includes weight history, belts or ranks by sport and personal achievements.
- Coaches organize YouTube and VK links in two levels of categories and choose the audience for each video. A dated group practice can contain several videos in the coach's chosen order.
- Server-side authorization scopes every record. An athlete's personal account is never a child record deleted with a coach.

## Athlete tools

1. **Round timer.** Athletes and coaches open the local timer from Home after signing in. A program defines preparation, work, rest and the number of rounds. Users can save programs and return to an active timer after locking the phone.
2. **Apple Health.** On Home, athletes see today's steps and walking/running distance below their next training session. The summary is also available to athletes who train independently. Tapping it opens the seven-day activity view, which is also reachable from Progress. The athlete chooses whether to connect Apple Health. Each metric has its own iOS read permission, and a missing measurement is shown separately from a measured zero. The preference belongs to the current account on that iPhone. Measurements stay on the device.
3. **Training materials.** Athletes can open today's practice from Home or use the right-hand category menu in Materials. Videos open inside Matori using the provider's embedded player. Before opening it, the app verifies the viewer's access again.
4. **Tournaments.** Shaka Sports, ACBJJ and the federation calendars supply dates and participation details. Cards display the organizer's event poster where available. Opening the card shows the full title, venue, published facts and official links in Matori. An athlete can enlarge the poster and return to the same date and sport filter. A multi-day event remains visible through its final day.

## Brand Commitments

The owner supplied Matori Brand Kit 1.0 on 8 December 2026 for the app, its web surfaces and its App Store listing. Write **Matori** in Latin script without inflection in Russian. Use the supplied outlined logos, icon artwork, type and colour roles. Branding and interaction decisions follow the kit and the implemented [design system](DESIGN.md).

Show the Matori wordmark on its own. The owner will decide on any future tagline. Form labels, role choices and account instructions describe the action at hand.

Keep the role-specific five-tab navigation. Root screens lead with content and actions. The owner requested native interaction and accessible text sizing for real training-day use.

Matori is an update to the existing iPhone app in App Store Connect (ID `6843556311`). The iOS bundle and APNs topic `ru.iborcuha.app`, legacy invitation and account links, server addresses and Keychain namespace identify the existing installation and its accounts.

## Operating Context

Quick phone interactions around training sessions; coaches take attendance and record payments. Athletes consult schedules and check in. Fast first rendering and large touch targets matter. Server provisioned by user on Beget; credentials stay outside source control and logs.

## Evidence on Hand

The legacy web implementation is available at commit `12ff85d4b2904af2a0639dc6664d5f41f63e1ee6`. Production SMTP uses `hello@iborcuha.ru`. The live registration check covered queueing, email delivery, verification, login and deletion of a temporary account. The API uses trusted HTTPS on its IP address. Apple processed Matori 1.0 (3) and made it available to the internal TestFlight group. Push signing and the production APNs key are configured. Physical iPhone push delivery remains to be verified. Test fixtures are isolated and labeled. [Mail verification](docs/MAIL_SETUP.md) · [App Store and TestFlight](docs/TESTFLIGHT.md)

## Product Principles

1. Independent identity; explicit, revocable relationships.
2. One completed action produces one durable effect.
3. Coach tools prioritize fast everyday work.
4. Native navigation and legible data before decoration.
5. Explicit empty, loading, offline, and recoverable error states.
