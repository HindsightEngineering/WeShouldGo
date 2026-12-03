# App Store submission kit — We Should Go 1.0

Everything App Store Connect asks for, plus the one-time setup that has to happen outside the code.

## 1. One-time setup (developer account / CloudKit Console)
| Step | Where | Notes |
|---|---|---|
| App ID `com.kylehamilton.weshouldgo` with **iCloud (CloudKit)**, **Push Notifications**, **App Groups**, **WeatherKit** | developer.apple.com → Identifiers | Automatic signing usually creates these. For WeatherKit, also enable the **WeatherKit service** under *Services* for the App ID. |
| Widget App ID `com.kylehamilton.weshouldgo.WeShouldGoWidgets` with **App Groups** | same | |
| App Group `group.com.kylehamilton.weshouldgo` | same | Used by the app and the widget |
| iCloud container `iCloud.com.kylehamilton.weshouldgo` | same | |
| **Deploy the CloudKit schema to Production** | CloudKit Console → Schema → Deploy Schema Changes | **Required before release**, or sync fails for App Store users. First run the app (Debug) on a device and exercise every record type (trip with flight, stay, stop, activity, packing list, note, document, reminder, traveler, template, settings, Global Entry, loyalty, passport, redress) so the development schema has all types and fields. Check that `memberNumber` and `number` show as **encrypted** fields. |
| Create the app record | App Store Connect → Apps → + | Name "We Should Go", primary language English (U.S.), bundle ID above, SKU `weshouldgo-ios` |
| Publish the privacy policy & support pages | any static host (e.g. GitHub Pages) | Text in `privacy-policy.md` and `support.md`. Update the URLs in `WeShouldGo/App/AppLinks.swift` and in App Store Connect |

## 2. Build & upload
1. Bump `MARKETING_VERSION` (1.0) / `CURRENT_PROJECT_VERSION` (build number) for each upload.
2. Product → Archive (scheme **WeShouldGo**, destination *Any iOS Device*). Repeat with *My Mac* for the Mac app (same record; Universal Purchase is automatic with the same bundle ID).
3. Organizer → Distribute App → App Store Connect → Upload. Automatic signing switches `aps-environment` to production.
4. TestFlight: add the family as internal testers to test sharing between Apple IDs before review (see `SHARING_CHECKLIST.md`).

Already in the project:
- `ITSAppUsesNonExemptEncryption = NO` (only Apple-provided encryption: HTTPS / CloudKit / Data Protection)
- Privacy manifests for the app and widget (`PrivacyInfo.xcprivacy`)
- Usage strings for Face ID and Calendars
- Category: Travel
- Developer/spike menus compiled out of Release (`#if DEBUG`)
- App icon with light, dark and tinted variants
- Weather attribution

## 3. App Store Connect metadata
See `metadata.md` (name, subtitle, promotional text, description, keywords, what's new, categories, age rating answers, App Privacy answers, review notes, screenshot plan).

## 4. Known items before a public release
- Placeholder URLs in `AppLinks.swift` must point at real pages.
- Sharing has only been unit-tested. Run `SHARING_CHECKLIST.md` on two devices via TestFlight before submitting.
- Optional: the Time Sensitive notification entitlement (not added; reminders still work as normal notifications).
- The app uses the user's own iCloud only; there is no server, account system or analytics.
