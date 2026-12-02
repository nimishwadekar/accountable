# Accountable

Accountable is a mobile-first Flutter web app backed by Google Sheets.

## Configuration

The app reads runtime settings from the committed [`assets/config.json`](./assets/config.json) asset. Set `dataSource` to `"csv"` for local fixture mode or `"sheets"` for Google Sheets mode, then restart the app.

`oauthOrigin` is the production GitHub Pages origin. `additionalOauthOrigins` keeps the local development origin available. Add both origins as authorized JavaScript origins for the Google OAuth client.

Set `migration_assistance` to `true` to append the read-only Migration Assistance tab. It requires a `TransactionsToMigrate` sheet (or bundled CSV fixture) with the same columns as `Transactions`.

The web client ID and spreadsheet ID are not secrets; OAuth access tokens are never stored in this file.

After the first successful sign-in, the app remembers the account email, the short-lived (~1 hour) Sheets access token, and its expiry in browser storage (`accountable.auth_session.v1`) so subsequent launches skip Google's One Tap prompt entirely. A stored token is only reused while it is still valid and is cleared on sign-out; nothing stored can mint new tokens.

## Per-file spreadsheet access

The app authorizes with the `drive.file` scope instead of the account-wide `spreadsheets` scope, so its tokens can only reach the one spreadsheet you explicitly connect to it — never the rest of your Google Sheets. Connecting happens through Google's own file picker: the first data load after a new sign-in opens a picker dialog, you choose the spreadsheet configured in `assets/config.json`, and Google records a per-user, per-file, per-project grant that persists until you revoke the app. Sign out, new browsers, cleared storage, and token expiry do not require reconnecting; only revoking the app in your Google Account settings, changing the OAuth client (Cloud project), or pointing `spreadsheetId` at a different spreadsheet does — and in those cases the app detects the missing grant and offers the picker again.

One-time Cloud Console setup for the per-file flow:

1. Enable the **Google Picker API** (`picker.googleapis.com`) in the Cloud project.
2. Add the `https://www.googleapis.com/auth/drive.file` scope to the OAuth consent screen's scope list.
3. Optionally create an API key and set `pickerApiKey` in `assets/config.json` (Google's Picker guide describes this key; the picker generally works without it when an OAuth token is present, and the key is not a secret).

The picker binds the grant using the Cloud project number, which the app derives from the numeric prefix of `googleClientId`.

## Daily history Sheets

Google Sheets mode requires a `Metadata` sheet with `metadata_key,metadata_value` headers and both `daily_processed_through` (last fully processed day) and `achievement_tracking_start_date` (milestone tracking start). Daily maintenance reports an error if the checkpoint is missing; set it to the latest date covered by all three daily history sheets before connecting.

If the milestone start date is still in the legacy `Achievements!H1:H2` range, copy its date into the `Metadata` row for `achievement_tracking_start_date`. The app no longer reads the legacy range; it does not migrate this value automatically.

The `DailyAccountBalances` sheet uses `balance_id,balance_date,account_id,balance,retrieved_at`; remove the old `balance_usd` column and place `retrieved_at` in column E. USD balances are calculated from the native balance and the applicable exchange rate. Daily exchange rates, account balances, and net worth are stored as change points; readers carry the last value forward through the metadata checkpoint. Use **Settings → Rebuild daily tables** to compact existing dense history.

## Vaults

Manually add `parent_account_id` as column I in the live `Accounts` sheet, even if you don't use vaults. Leave it blank on physical accounts. To create a vault, add an account row with its own ID, its parent's ID in column I, the same currency and account type as the parent, and a zero opening balance. Fund it with a normal transfer. There is no in-app creation or automatic Sheet migration. If you backdate a vault into already-processed history, the app may prompt you to rebuild daily tables.

An account can only close with a zero end-of-day balance. Settle the balance on or before the closing date, including each vault's balance if closing its parent.

## Local development

```bash
/Users/nwadekar/flutter/bin/flutter pub get
/Users/nwadekar/flutter/bin/flutter run -d chrome --web-port 9000
```

## GitHub Pages deployment

A push to `main` runs [`.github/workflows/deploy-pages.yml`](./.github/workflows/deploy-pages.yml) and publishes the app at:

`https://nimishwadekar.github.io/accountable/`

Before the first deployment:

1. In the repository’s **Settings → Pages**, select **GitHub Actions** as the source.
2. In Google Cloud OAuth client settings, add `https://nimishwadekar.github.io` and `http://localhost:9000` as authorized JavaScript origins.
3. Confirm the Google OAuth client allows the deployed site to use the configured Sheets scope.

The workflow builds with `/accountable/` as the Flutter web base path. The `oauthOrigin` value must contain only the origin, not `/accountable/`.
