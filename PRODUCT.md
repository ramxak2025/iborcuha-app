# iBorcuha

<!-- impeccable:product-schema 1 -->

## Platform

ios

## Stack

User selected native Swift. SwiftUI application, Swift 6 concurrency, iOS 18+ implementation baseline (engineering assumption). Dedicated server API and PostgreSQL; server language delegated to engineering. Web is exclusively for the owner as super-admin. No React Native, Expo, Flutter, or Android client. No web athlete/coach client.

## Users

Athletes and martial-arts coaches. One account may be both. Athletes are independent, may connect to multiple coaches, retain personal history when leaving, and join via invitation/code. Coaches own their groups and business records. The owner administers users, clubs, and the platform in a separate web panel. A coach can have one optional club affiliation. Affiliation is profile metadata and leaves athlete connections, group ownership, and finance permissions unchanged.

## Capabilities and Constraints

- Email/password registration and login; email verification via a link grants access automatically. Phone is optional in the profile. No admin approval for ordinary accounts.
- Athlete tabs: Главная, Расписание, Турниры, Материалы, Прогресс.
- Coach tabs: Главная, Команда, Турниры, Финансы, Материалы.
- Profile and role switching are accessible through the Home avatar, never a sixth tab.
- Tournaments are an intentional placeholder, not a working tournament engine.
- No workout diary and no chat. Coach announcements to selected groups, with notifications.
- Manual payment accounting only. Memberships may be time-based or visit-based. Athlete sees receipts, expiry, and remaining visits per coach.
- Attendance is either coach-marked or athlete QR check-in. One class charges at most one visit; reversing an attendance returns the visit. QR is bound to the class and access is checked on the server.
- Athlete progress: history of weight, belts/ranks by sport, and personal achievements. Personal competition achievements do not create a tournament module.
- Material library: YouTube/VK links, categories, group access. No video/file uploads.
- Server-side authorization scopes every record. An athlete's personal account is never a child record deleted with a coach.

## Brand Commitments

Name: iBorcuha. User explicitly requested UFC / ADCC / BJJ visual energy: disciplined combat-sport typography, decisive hierarchy and athletic intensity. Use an original identity; no implied affiliation or copied organization logos.

On 6 December 2026 the user rejected the first implementation as visually boring and requested a substantially more contemporary, impressive, interactive native experience. The original form-heavy light layout is now an anti-reference, not a visual authority. The approved functions and five-tab navigation remain. User explicitly authorizes delivery to an internal TestFlight group.

The user subsequently required UX/UI design and implementation exclusively by Astra Max and a craft level comparable to leading international apps. The first redesign implementation by Sol is a draft for the new Astra Max design owner to reconsider, not an approved visual target.

The user supplied the iBorcuha logo, requested purple as the app's visual identity, and asked to remove duplicate large headings from the root tabs.

## Operating Context

Quick phone interactions around training sessions; coaches take attendance and record payments. Athletes consult schedules and check in. Fast first rendering and large touch targets matter. Server provisioned by user on Beget; credentials stay outside source control and logs.

## Evidence on Hand

Legacy repository audited at main commit 12ff85d4b2904af2a0639dc6664d5f41f63e1ee6. Legacy app contained global unscoped data fetches; do not port that API design. VDS was empty when inspected. Production SMTP uses hello@iborcuha.ru. The live registration check covered queueing, email delivery, verification, login, and deletion of the temporary account. The production API uses trusted HTTPS on its IP address. App Store Connect accepted iOS 1.0 (2) for the owner's internal TestFlight group. Push signing and the production APNs key are configured. Physical iPhone push delivery remains to be verified. Test fixtures must be isolated and explicitly labeled. [Mail verification](docs/MAIL_SETUP.md) · [TestFlight delivery](docs/TESTFLIGHT.md)

## Product Principles

1. Independent identity; explicit, revocable relationships.
2. One completed action produces one durable effect.
3. Coach tools prioritize fast everyday work.
4. Native navigation and legible data before decoration.
5. Explicit empty, loading, offline, and recoverable error states.
