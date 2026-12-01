# TapSense — store privacy answers (release step 2, 2026-11-27)

Website (public GitHub repo `tapsense-site`, GitHub Pages):
- `index.html`, `privacy.html` (privacy policy URL for both stores), `delete-account.html` (Play "delete account" URL)
- Placeholders to replace in all three files: `CONTACT_EMAIL`, `DEVELOPER_NAME`, `SUPABASE_REGION` (Supabase → Project Settings → General), `BACKUP_DAYS` (Free plan: no backups → remove that sentence; Pro: 7).
- Decision (2026-11-28): stay on the Gemini **free tier**. privacy.html section 3 now discloses that Google may use the content and human reviewers may read it. Google's free-tier terms also say not to submit personal info, so before a public release, either switch to paid or make AI opt-in.
- Privacy policy URL: https://simranchikkala.github.io/tapsense-site/privacy.html (custom domain tapsenseapp.sg removed).
- The app must also link to the policy: Settings → "Privacy policy" tile (url_launcher).

## Google Play → App content → Data safety

- Does your app collect or share any of the required user data types? **Yes**
- Is all user data encrypted in transit? **Yes**
- Do you provide a way for users to request deletion? **Yes** (in-app, plus the delete-account.html URL)
- Shared with third parties: **No** for everything. Supabase, Firebase and Gemini are service providers, which Play doesn't count as sharing.

| Play category → type | Collected | Required? | Purposes | Notes |
|---|---|---|---|---|
| Personal info → Email address | Yes | Required | Account management, App functionality | |
| Personal info → Name | Yes | Optional | App functionality | |
| Personal info → User IDs | Yes | Required | Account management | Supabase user id |
| Financial info → Other financial info | Yes | Required | App functionality | Logged transactions, budgets, goals |
| Audio → Voice or sound recordings | Yes | Optional | App functionality | Tick "processed ephemerally" (sent to Gemini, not stored on server) |
| App activity → Other user-generated content | Yes | Optional | App functionality | Notes, wallet names |
| App activity → App interactions | Yes | Optional | App functionality | Wallet events (taps, buzzes) |
| App info & performance → Crash logs | Yes | Required | Analytics | Crashlytics |
| App info & performance → Diagnostics | Yes | Required | Analytics | Crashlytics |
| Device or other IDs | Yes | Required | App functionality, Analytics | FCM token, Crashlytics install id |

Not collected (they stay on the phone): location, installed apps, in-app foreground-app checks (Usage Access), contacts, photos.

Other Play declarations:
- **Financial features:** "Personal finance: budgeting / expense tracking only". No loans, payments processing, crypto or banking services.
- **Ads:** No. **Target audience:** 18+ (simplest; avoids the Families policy).
- **Usage access (PACKAGE_USAGE_STATS):** expect questions in review. Explain that it is used on-device only, is optional, is user-enabled in Settings, and serves the core feature (detecting a QR payment to draft a transaction). A short demo video helps.
- **Health / news / government / COVID:** No.

## Apple → App Store Connect → App Privacy

- Tracking: **No** (no data used for tracking, no ATT prompt needed)

| Apple type | Linked to user | Purpose |
|---|---|---|
| Contact Info → Email Address | Yes | App Functionality |
| Contact Info → Name | Yes | App Functionality |
| Financial Info → Other Financial Info | Yes | App Functionality |
| User Content → Audio Data | Yes | App Functionality |
| User Content → Other User Content | Yes | App Functionality |
| Identifiers → User ID | Yes | App Functionality |
| Identifiers → Device ID | Yes | App Functionality (push token) |
| Usage Data → Product Interaction | Yes | App Functionality (wallet events) |
| Diagnostics → Crash Data | No | App Functionality |

Privacy Policy URL: `https://simranchikkala.github.io/tapsense-site/privacy.html`