# Accountable functional specification

This document is the functional source of truth for Accountable. It describes intended behavior, business rules, data-loading behavior, algorithms, and acceptance criteria. It should be updated whenever functionality changes.

Status labels:

- **Implemented:** present in the current app.
- **Planned:** agreed behavior not implemented yet.
- **Deferred:** intentionally out of scope for the current phase.

## Product scope

Accountable is a mobile-first Flutter web app for a single user. Google Sheets is the planned production data source. Local CSV fixtures are used for development and tests.

The app supports transaction entry, financial balances, historical daily analysis, and future budgeting.

## Data sources

### Local CSV mode — implemented

- CSV fixtures are bundled from [`test_sheets/`](./test_sheets/).
- The asset repository loads the runtime tables into an immutable snapshot.
- Local Chrome mode can persist the complete dataset in browser storage for transaction-entry testing.
- Bundled CSV assets remain read-only.
- Local CSV mode is selected from the committed [`assets/config.json`](./assets/config.json) asset.

### Google Sheets mode — partially implemented

Google Sheets will be the default production data source.

- Direct Google OAuth and Google Sheets API.
- No Firebase services.
- OAuth development origin is loaded from the committed [`assets/config.json`](./assets/config.json) asset.
- Only the configured Google account is authorized.
- Only the Sheets read/write scope is requested; Drive access is not requested.
- The spreadsheet ID, allowed-email value, client ID, OAuth origin, and scope live in checked-in, non-secret configuration.
- Editing and deletion are deferred; appending transactions is supported first.

## Daily manual valuations — implemented

The `DailyManualValuations` table stores externally observed asset and liability balances:

```text
valuation_id,date,account_id,value
```

The account's currency is inferred from `Accounts.currency`. The account's `account_type` determines whether its balance is valuation-derived.

For now:

- `cash` accounts use transaction-derived balances.
- `asset` and `liability` accounts use `DailyManualValuations`.
- The Assets & Liabilities section within Accounts lists only accounts with `uses_manual_valuations=TRUE`.
- `Accounts.account_type` values are `cash`, `liability`, or `asset`; `uses_manual_valuations=TRUE` is valid only for `asset` or `liability` accounts.
- `uses_manual_valuations` accepts Google Sheets boolean output (`TRUE`/`FALSE`, including normalized casing) and rejects other values.
- Valuation dates use the user's local calendar timezone for every account.
- The valuation form order is account, date, valuation. The date defaults to yesterday, the latest day the daily tables have processed.
- The valuation is entered in the selected account's currency.
- Daily valuation batch saves are all-or-nothing; blank, malformed, negative, duplicate, or out-of-range values prevent the entire batch from saving.
- Saving valuations appends the rows and adopts them locally; the follow-up net-worth rebuild rewrites `DailyNetWorth` from the earliest valuation date and is adopted the same way, so a valuation save re-reads no full tables.
- Manual valuation values are stored with their actual sign in Sheets; liability values are negative and displayed negative without additional sign inversion.
- Duplicate account/date valuation entries are prevented.
- Dates before an account's opening date and after its closing date are disabled.
- Existing account/date valuation dates are disabled.
- When no account is eligible for the selected date, the valuation form explains why — no accounts use manual valuations, no valuation account was open on the date, or every open one already has a value — instead of showing an unexplained empty list.
- If account selection changes and the selected date becomes invalid or duplicated, the date is cleared.
- If a valuation is missing on a date, analysis carries forward the latest prior valuation; an explicit stale indicator remains future work.
- `DailyAccountBalances` remains limited to open `cash` accounts.
- `DailyNetWorth` combines ledger-derived balances with manual valuations for `asset` and `liability` accounts.
- Future UI work may color-code positive account classes (`cash`, `asset`) and negative account classes (`liability`) and show explanatory subtext.
- Transfer account-type pairs are allowed without validation restrictions; transfer interpretation will be designed when transfer analysis is implemented.

## Account schema and ledger balance

`Accounts` now contains:

```text
account_id,name,account_type,currency,opening_balance,opening_date,closing_date,uses_manual_valuations,parent_account_id
```

- `account_type` is `cash`, `liability`, or `asset`.
- `uses_manual_valuations` is case-sensitive `TRUE` or `FALSE`.
- Manual valuation accounts must have `opening_balance=0`.
- Current ledger balances are calculated from opening balances plus transaction effects.
- `current_balance` is not stored in Accounts.
- `parent_account_id` is blank for physical accounts and identifies the physical parent for a vault. Vaults start at zero, share the parent's currency and type, and must be ledger-backed within the parent's lifetime. Vaults cannot be nested. Same-family transfers must have equal amounts on both legs.
- A physical account with at least one visible vault shows its total above compact, indented child rows connected by tree guide lines: each visible vault in display order, then an **Unallocated** row (the parent's own ledger balance) last. A zero unallocated balance hides that row, so the last vault takes the corner guide. With no visible vault — like accounts without vaults — the parent renders as a plain row with no Unallocated label, and the total is unchanged. Parent filters include all vaults; parent charts sum active vaults and the parent's own balance. Display preferences affect visibility, not totals. Net worth converts each physical account's total to USD once.
- Each account must end its closing date with a zero balance, after applying all activity on that date. Manual valuation accounts use their latest valuation as of the closing date. Closure validation uses the source ledger and valuations, not derived daily rows.

## Runtime table schemas

Current column order is part of the Sheets/CSV contract:

```text
Currencies: currency_id, currency_symbol, decimal_places
Transactions: transaction_id, date, description, category, transaction_type, source_amount, source_account_id, dest_amount, dest_account_id, tag, created_at
TransactionsToMigrate: transaction_id, date, description, category, transaction_type, source_amount, source_account_id, dest_amount, dest_account_id, tag, created_at
DailyExchangeRates: rate_id, rate_date, currency, rate_to_usd, source_rate_date, retrieved_at
DailyAccountBalances: balance_id, balance_date, account_id, balance, retrieved_at
DailyNetWorth: net_worth_id, net_worth_date, amount, retrieved_at
Metadata: metadata_key, metadata_value
DailyManualValuations: valuation_id, date, account_id, value
DisplayPreferences: entity_type, entity_id, display_order, show_in_app, show_in_entry_forms
TransactionTemplates: template_id, name, transaction_type, date, description, category, tag, source_account_id, source_amount, dest_account_id, dest_amount, created_at, updated_at, is_favorite
IncomeAllocations: allocation_id, name, income_category_id, income_account_id, transfer_category_id, expected_amount_per_income, start_date, end_date, created_at, updated_at
Achievements!A:D: achievement_id, name, target_usd, earned
```

`Metadata` must contain `daily_processed_through` (the last date fully processed
across the three daily history tables) and `achievement_tracking_start_date`
(the shared milestone tracking start date). Daily maintenance fails with an
actionable error if the checkpoint is absent; metadata parsing rejects a missing
achievement start date.

`source_rate_date` records the actual Frankfurter date used when the requested sequential rate date fell on a weekend or holiday. Legacy local data without this column is read compatibly by treating `rate_date` as the source date. Google Sheets serial-number dates are normalized to calendar dates before freshness checks and parsing.

Rebuilds request the provider quotes for the entire history span with Frankfurter's time-range endpoint in a single call. Days the range response does not cover — non-business days are simply absent from it — fall back to the sequential per-date requests.

A currency the provider does not quote — a missing, null, or malformed quote — fails the maintenance pass with an error naming the currency and the query date instead of writing invalid history. Zero quotes are rejected the same way. Every row in the `Currencies` sheet must therefore be a currency Frankfurter supports.

For the template browser, add `is_favorite` as column N of the `TransactionTemplates` sheet, after `updated_at`. Set existing rows to `FALSE`; new favorites use `TRUE`. The app reads legacy A:M template rows as non-favorites during migration.

The runtime data snapshot contains:

- Accounts
- Categories
- Currencies
- Tags
- Transactions
- DailyExchangeRates
- DailyAccountBalances
- DailyNetWorth
- DailyManualValuations
- Metadata
- DisplayPreferences
- TransactionTemplates
- IncomeAllocations
- Achievements and the Metadata keys above

`TransactionTypes.csv` is not runtime data. Transaction types and their validation rules are defined in Dart.

## Transaction model

### Income allocations — implemented

An income allocation identifies:

- `income_category_id`: the income category being allocated.
- `income_account_id`: the account receiving that income.
- `transfer_category_id`: the category assigned to the initial allocation transfer.
- `expected_amount_per_income`: expressed in the income account's currency.
- `start_date` and optional `end_date`: the active recognition period.

Matching allocation transfers must be `transfer` transactions whose source account is `income_account_id` and whose category is `transfer_category_id`. The transfer source amount is the allocated amount; destination accounts and descriptions are not used for matching. Intermediate or terminal transfers should remain uncategorized to avoid double-counting.

Income-allocation expected and actual amounts are displayed in the income account's native currency. They are not USD-converted.

A transfer category is mandatory for every transfer transaction and must allow `transfer`. Two allocations may not reuse the same transfer category for the same `(income_category_id, income_account_id)` pair.

### Supported transaction types

The first version supports:

- `expense`
- `income`
- `reimbursement`
- `transfer`

The rules are extensible so future transaction types can define their own requirements.

### Required sides

| Type | Source account and amount | Destination account and amount | Category |
|---|---|---|---|
| Expense | Required | Empty | Required |
| Income | Empty | Required | Required |
| Reimbursement | Empty | Required | Required |
| Transfer | Required | Required | Required |

Missing values are represented as `null` in Dart. A numeric zero remains distinct from a missing value.

### Entry-only requirements

New transactions entered through the app require:

- A manually selected transaction date.
- A non-empty description.
- A selected tag.
- Valid required account and amount sides.
- A valid category when required by the transaction type.
- Every referenced account must be active on the transaction date; opening and closing boundaries are inclusive.

Existing legacy rows may have blank descriptions or tags while migration is pending. Parsing legacy data is less strict than validating new entries.

### Timestamps and dates

- `created_at` is generated automatically using the current UTC timestamp.
- New timestamps use ISO 8601 with a `Z` suffix.
- The transaction `date` is selected manually by the user and represents a local calendar date.
- The transaction date is never inferred from `created_at`.
- `created_at` is not displayed in the UI.

### IDs and currencies

- New transaction IDs are unique 12-character base62 values generated by the app.
- The generator checks all existing transaction IDs and regenerates on collision.
- Existing transaction IDs from imported or historical data are preserved unchanged.
- Category and tag values use stable keys.
- Each account has one currency; selecting an account determines the currency for that side.
- Cross-currency transfers store separately entered source and destination amounts.
- A transfer-specific exchange-rate field is not required initially.
- Transfers may include source and destination fees. Each fee creates a separate `Financial Fees` expense transaction.
- Same-currency transfers use one amount field; source fees reduce the transfer amount and destination fees remain separate expenses.
- Cross-currency transfers keep the entered destination amount; a source fee reduces only the transfer's source amount.
- Transfer plus fee transactions are written atomically as one batch. The transfer row leads the batch, followed by the source fee and then the destination fee; fee `created_at` timestamps are one and two seconds after the transfer's so same-day ledger order is stable.

### Monetary arithmetic

- Monetary values are stored internally as integer minor units.
- Currency metadata defines decimal places.
- Exchange rates use decimal arithmetic.
- Preserve the full exchange rate during calculations.
- Round only the final converted monetary result to the target currency's minor unit.

## Migration Assistance — implemented when enabled

When `assets/config.json` contains `migration_assistance: true`, the normal app remains available and a **Migration Assistance** tab is appended to the main navigation. `TransactionsToMigrate` uses the same A:K headers as `Transactions`, but `transaction_id` and `created_at` may be blank until finalization. All other transaction data is validated normally. Migration write actions are available only with a writable Google Sheets connection; local and offline views remain read-only.

It displays every account from `Accounts`, including accounts without migration activity:

- Active opening balance.
- Native-currency net change caused by migration transactions.
- Reverse-calculated balance before those older transactions:

```text
pre-migration balance = active opening balance - migration net change
```

Source amounts decrease source accounts; destination amounts increase destination accounts.

**Finalize Transactions** rejects batches over 9,999 rows. In sheet row order, it assigns each row an ID of `MIG` + a shared six-character uppercase alphanumeric batch token + a four-digit sequence (`0001`–`9999`). It assigns UTC ISO-8601 `created_at` timestamps beginning at the current time and increasing by ten seconds per row. Finalization writes these values to the migration sheet and is idempotent.

After finalization, the page reports whether every migration date is strictly earlier than the oldest pre-migration date in `Transactions`. On later reloads, rows whose IDs match the current migration batch are excluded from that baseline so the imported dates do not change the comparison. If the dates are not strictly earlier, the page warns that the main transaction sheet must be manually organized, and a separate warning dialog with Cancel/Continue appears before migration. **Migrate Transactions** also requires confirmation, including a reminder to manually update account opening balances and dates. It inserts rows immediately below the main Transactions header and copies the finalized migration values into them. The migration sheet remains intact; generated IDs prevent duplicate imports on retry. A single Sheets structural batch performs the row insertion and copy, and successful migration triggers daily-history reconciliation. The migration sheet may be empty while migration assistance is enabled.

## Navigation and screen behavior

### Browser navigation, keyboard, and focus conventions — implemented

The app follows the standard web conventions for a single-page app:

- Every section has a clean URL (`/transactions`, `/analysis`, …). Switching sections pushes a browser history entry; browser Back and Forward walk sections. App entries are marked in the invisible history entry state, so the address bar carries no app-internal markers (the legacy `?app=1` marker is stripped from the URL when an old bookmark is loaded).
- Browser Back and Forward close the topmost open overlay (dialog, sheet, or the transaction entry flow) before switching sections. The press dismisses the overlay through its own graceful path — the entry flow's discard confirmation still guards unsaved input — and the section's history entry is restored so one press does not also navigate.
- Escape and an outside click dismiss every overlay through the same graceful path as the system Back gesture: dialogs and confirmations cancel (a null result means "no"), the entry flow runs its step-by-step close with the discard confirmation, and error dialogs acknowledge. The daily-history rebuild dialog cannot be dismissed while a rebuild is running.
- The browser tab title reflects the visible section (`Transactions — Accountable`), so tabs and history entries name the page.
- Closing an overlay returns keyboard focus to the control that opened it; if that control no longer exists, focus is left where the framework puts it.
- While the transaction entry flow or the income allocation editor holds unsaved input, the browser asks for confirmation before the page is discarded (refresh, close, or navigate away).

### Responsive shell — implemented

- Dashboard/Overview is the initial section.
- Compact widths use a bottom `NavigationBar`.
- Wider layouts use a `NavigationRail`; extended widths show labels.
- Sections are Overview, Transactions, Accounts, Analysis, and Settings.
- Loading and data-load error states are displayed before the main content.

### Overview — implemented

The Overview page shows:

- Amounts use currency symbols with a separating space and thousands separators.
- Main positive amounts are green and main negative amounts are red.
- Menu labels and screen titles use title capitalization.
- Chart x-axis labels use `dd-MMM` dates; y-axis labels and tooltips use grouped amounts. Hover dates render as day-month-year ("3 Oct 2026").
- Chart limits are not labeled; positive/negative lines and tooltip foregrounds use green/red by value.
- Positive main amounts are green; negative main amounts are red.
- Current Account Balances excludes manual valuation accounts.
- A Latest Assets & Liabilities Valuation section appears after current account balances with an as-of subtitle.
- Individual valuation rows do not repeat the section-level as-of subtitle.

1. Latest daily net worth.
2. An `As of YYYY-MM-DD` subtitle for that net-worth value.
3. `Unavailable` when no daily net-worth row exists; no fallback estimate is calculated.
4. Current account balances calculated from `Accounts.opening_balance` plus all transactions.
5. A label explaining that account values are current ledger balances through the latest transaction.

The Overview page does not currently show current-month spending, income, category totals, charts, or recent transactions as headline content.

### Transactions — implemented

- Shows all transactions by default, newest first.
- Groups rows by manually assigned transaction date.
- Does not display `created_at`.
- Compact rows show description, amount, category/tag, and account information.
- Transfers show both source and destination sides.
- Mobile filters use a bottom sheet.
- Desktop filters appear inline.
- Date ranges include both start and end dates.
- Filters include date range, type, account, category, and tag.
- A scroll-to-top action appears after scrolling down.
- Tapping a row opens read-only details with Edit and Delete actions (hidden while offline in restricted startup mode; migration-assistance rows stay read-only).
- Editing and deletion of transactions are implemented; see "Transaction editing and deletion".
- The Transactions page has the Add Transaction action; other sections do not currently have it.

### Transaction entry — implemented

- One Add Transaction action opens a type chooser.
- The chooser uses a bottom sheet on compact widths and a dialog on desktop.
- One shared form supports all four transaction types.
- Description appears at the top of the form and is mandatory.
- Date defaults to today's local date but remains editable.
- Tag is mandatory and selected from existing Tags data.
- New tags are currently added in Sheets rather than from the form.
- Successful submission returns to the list and shows confirmation feedback.
- Local mode persists the complete test dataset in browser storage.

Specialized quick-entry forms may later reuse the same transaction builder and validation rules.

### Transaction editing and deletion — implemented when online

- Tapping a transaction's details Edit action opens the full entry form for that transaction type, prefilled with its values: date, description, account(s), amount(s), category, and tag. The type is locked; changing type means deleting and re-adding.
- Saving runs the same write validation as adding, but against the mutated ledger: account lifetimes and currencies for the edited row, and the closing-balance rule with the old row replaced. The row keeps its `transaction_id` and `created_at`, so it is updated in place and ledger order is unchanged. Saving with no changes performs no write and no history maintenance.
- The footer offers Cancel (discard confirmation when there are unsaved edits) and Save Changes. A delete action in the header asks for confirmation, then deletes.
- Deleting removes the row from the Transactions sheet so the rows below move up, after validating the remaining ledger against the closing-balance rule — deleting a row can unbalance a closed account's end-of-day balance just like adding one can.
- Rows are located by scanning the `transaction_id` column, never by position; after each mutation the app verifies the outcome (the edited ID occupies exactly one row; deleted IDs are gone) and surfaces ambiguous results rather than retrying them.
- Transfer edits omit the fee section entirely: `Transfer Fee - …` rows are ordinary expense transactions, managed by editing or deleting them as their own rows.
- Editing the date does not move the sheet row; the ledger sorts by date in the app. Physical sheet order is append order.
- Daily history: an edit or delete dated within the processed range runs the full reconcile pass, exactly like a backdated add. An edit considers both the old and the new date — moving a transaction out of the processed range still leaves stale rows at the old date. Deletes dated after the checkpoint need no repair. Deleting the last remaining transaction routes to the daily-table rebuild pass, because reconcile cannot repair an empty ledger.
- Not available in restricted (offline) startup mode. Pending-upload batches are always flushed before the app goes online, so an editable transaction is never mid-upload.
- Local CSV mode rewrites the Transactions table for the row; the same validation applies.

### Transaction templates — implemented

- Add Transaction opens one searchable browser grouped by Expense, Income, Reimbursement, and Transfer.
- Search is live and case-insensitive across template name, displayed category name, and transaction type.
- Each row shows its category. Favorites appear first within each transaction type in sheet row order; other templates follow alphabetically.
- Favorites can be toggled in the app. New templates can be created in the app; existing template definitions are edited directly in Sheets.
- New Transaction opens the ordinary type chooser.
- Template values are fixed and hidden as inputs during entry, and shown in a compact inline `Saved values` summary below the template name. Missing required values are requested, while an unset date defaults to today and remains editable.
- Description patterns may include required `{Descriptive Label}` placeholders. Repeated labels share an input, inputs follow first-occurrence order, and `{{`/`}}` insert literal braces. The final composed description is previewed inline.
- Malformed description patterns and missing fixed category/tag/account references make a template unavailable with an explanation.
- Template use saves the resulting ordinary transaction directly; it does not show a separate review screen. Transfers retain the ordinary optional source/destination fee controls.
- The `TransactionTemplates` Sheets header adds column N, `is_favorite`, after `updated_at`. Use `TRUE`/`FALSE`; existing rows should be initialized to `FALSE`. Legacy A:M rows are read as non-favorites.
- No in-app editor for existing template definitions is provided; edit them in Sheets.

### Assets & liabilities — implemented

Assets and liabilities are shown as a separate section within Accounts. The section lists only `asset` and `liability` accounts and provides an Add valuation action.

The form order is:

1. Account
2. Date
3. Valuation

The date picker disables dates before opening, after closing, or already used for that account. Liability values are entered as positive amounts and signed negatively only during net-worth calculation.

### Accounts — implemented

The Accounts destination contains separate Cash Accounts and Assets & Liabilities sections. It shows account rows with:

- Account name
- Account type
- Current ledger balance
- Account currency formatting

The previous `/assets-liabilities` route is replaced by `/accounts`.

### Net worth milestones — implemented

- The `Achievements` tab contains milestone definitions in `A:D`. The shared start date is stored in `Metadata` under `achievement_tracking_start_date`.
- Milestone rows use stable, user-entered IDs, custom names, unique ascending USD targets, and an `earned` boolean. All rows start as `FALSE`.
- The `earned` boolean records celebration acknowledgement: a `FALSE` row whose target qualifies waits for a celebration; the app writes `TRUE` after acknowledgment. The app derives earned months and averages from daily net-worth history rather than persisting those as separate Sheet columns.
- Milestones qualify using completed calendar-month averages. Sparse daily net-worth values carry forward through `daily_processed_through`; dates before the first saved value are missing.
- A mid-month start date skips that partial month. A start date before the first DailyNetWorth row is clamped to the first available daily value.
- The page shows the latest completed calendar month's average only; it does not display a current or provisional month-to-date average. Progress is measured between the prior milestone (or first eligible month's average) and the next ascending target.
- The Milestones page uses the app's navy/teal visual language with a more celebratory gradient panel, a prominent gold progress bar, and colorful earned-achievement cards.
- Pending milestones pulse the Milestones navigation icon. Opening the section presents full-screen celebrations one at a time, in ascending target order. Acknowledging a celebration marks its Sheet row `TRUE`; unacknowledged milestones remain pending.
- Historical qualifying milestones since the start date are celebrated retroactively. Multiple targets may qualify in the same month.
- The page shows earned milestones and the current next milestone. Earned state is re-evaluated from the Sheet definitions and available DailyNetWorth history.
- Validation errors in the Achievements ranges block the app, following the existing global data-validation behavior.

### Analysis — implemented

The first Analysis page contains:

- Manual valuation accounts use DailyManualValuations for individual history charts.
- Graph ranges begin at the first transaction date and end yesterday, both inclusive.
- Liability valuation signs are preserved from the source data.
- Chart tooltips use a light theme-compatible background.

- Net-worth history from `DailyNetWorth`.
- Selectable account history from `DailyAccountBalances`.
- Native-currency account values by default.
- A USD toggle derived from native balances and the as-of exchange rate; USD balances are not persisted.
- Date presets: 30 days, 90 days, year-to-date, and all history.
- All history as the initial selection.
- Inclusive calendar-date ranges.
- Missing-data warnings above affected charts.
- Interactive line charts using `fl_chart`.
- Stepped X axis for long ranges: a series longer than 365 points is divided into day windows (`step = ceil(spanDays / 365)`) and each window renders its **last** value, so every shown value is the real value as of that date — level series are never averaged. The first and last points are always kept, so the chart spans the true range and ends on the current value, and windows with no points emit nothing, preserving gaps. Ranges up to about a year render every day unchanged.
- Scrubbing snaps to the nearest previous point — the point at or before the pointer — and a pointer beyond the last point keeps the last point selected. The date chip at the selection's base stays centered on the selection but slides within the plot at the edges so it never overflows the graph.
- An **Average over** selector beside each range picker: None, 1W, 2W, 1M, 3M, 1Y. Windows are calendar tiles — Monday–Sunday weeks, ISO-week-pair fortnights (the grid restarts with week 1 of each ISO year), calendar months, calendar quarters, and calendar years. Only windows whose period fits the selected range are offered (YTD early in the year offers only None), and each chart's selection persists across sessions. A stored window the current range cannot show silently falls back to None without overwriting the stored preference. The first and last tiles are partial when history starts or ends mid-period, and tiles average the days that have values. Tiles are computed with lookback before the range so a tile the range crops still uses its complete period of data.
- With an average selected, the chart becomes the average graph: the tiles are its data — one point per tile on a tile-indexed X axis — so the daily line is replaced, not overlaid, and the daily values survive only through a faint min–max band behind the average line. Axis labels name the tiles ("2-8 May", "March 2026", "Jan-Mar 2026", "2026"), and hovering shows the tile's full date range ("2-8 May 2026", "1-31 March 2026") with its average, maximum, and minimum on a single line, separated by vertical bars — the maximum and minimum smaller than the average and colored green/grey/red by their own change. The label-clearance rule that keeps the value label from intersecting the graph applies to the band's max line as well as the main line. Selecting None restores the daily line.
- Both selector rows carry a caption to the left of the chips — "Date Range" and "Average Over" — in the chips' text style; the captions wrap under extreme text scales, and the chips share identical pill formatting.
- Monthly spending and income category breakdowns, including a tag filter.
- An error replacing the entire Analysis page when category conversion lacks historical FX data; the error lists missing currency/date pairs and offers a daily-table rebuild.
- Income-allocation progress shown in the income account's native currency.

Analysis uses daily tables, never current ledger calculations, for historical charts.

For closed accounts:

- The account series ends on `closing_date`, inclusive.
- Dates after closing are not considered missing.
- The chart subtitle indicates `Closed on YYYY-MM-DD`.

### Settings — partially implemented

Settings currently contains:

- A confirmed full rebuild action for derived daily tables when connected to Google Sheets.
- Rebuild progress and success/error feedback.
- A Refresh data action that reloads source data and reconciles derived daily tables.

Future Settings work:

- Google account status and sign-out.
- Data-source status.

## Algorithms and business rules

### Inclusive date range

For a date-only range:

```text
include transaction or daily point when:
  date >= startDate AND date <= endDate
```

Comparisons normalize values to calendar dates so time-of-day and timezone offsets do not exclude boundary dates.

### Current net worth

The Overview value is:

```text
latest DailyNetWorth row by net_worth_date
```

If no row exists, display `Unavailable`.

### Current account balance display

The Overview account value is calculated as:

```text
Accounts.opening_balance + all transaction effects
```

This is intentionally different from historical daily account snapshots. It reflects the ledger through the latest transaction.

### Historical account balance

Analysis uses:

```text
DailyAccountBalances.balance       // native currency
```

The USD value is derived from the native balance and the latest exchange-rate
change point on or before the requested date; it is not stored in the balance
sheet.

It does not use current ledger calculations for historical values.

### Global history start date

The global analysis and daily-table start date is the earliest `Transactions.date` currently present. This is the cutover date for the current dataset and expands backward automatically as older transactions are migrated.

- `Accounts.opening_date` does not determine the global analysis or graph period.
- Manual valuations dated before the earliest transaction date are ignored for daily net-worth construction.
- Account opening/closing dates still determine whether an account is eligible on an individual daily date.
- The current `opening_balance` is the account balance at the cutover/start of the current transaction history.
- During initial cutover, account opening dates may be set to the global transaction cutoff date; migration can move them earlier as historical transactions are added.

## Daily table inclusion and sparse storage rules

- Add exchange rates only for currencies used by at least one account open on that date.
- Add daily account balances only for accounts open on that date.
- An account is open when `opening_date <= date` and either `closing_date` is empty or `date <= closing_date`.
- Write the first value for each currency/account/net-worth series, then write a row only when its value differs from that series' latest prior value. Exchange rates compare `rate_to_usd`; account rows compare native `balance`; net-worth rows compare USD `amount`.
- Rebuilds apply the same change-point rule and replace stale rows for closed accounts or unused currencies. The processed-through checkpoint is updated only after all three tables are successfully written.
- Catch-up and reconciliation refuse to run when history lacks a required baseline (empty or late net worth, a missing initial exchange rate, or a missing initial account balance) and report which one is missing. During startup and manual refresh this surfaces a dialog offering the explicit rebuild; confirming it rebuilds the daily tables and resumes loading the refreshed snapshot.

### Missing daily data

For a requested date range:

1. Enumerate every calendar date inclusively.
2. Carry each currency/account/net-worth value forward from its latest saved change point through `daily_processed_through`.
3. Report dates before a series' first value, or beyond the processed-through checkpoint, as missing.
4. Display a warning above the affected chart.

Closed account ranges stop at the closing date before missing-date detection.

### Chart x-axis

Charts use the actual day offset from the first point/date as the x-coordinate rather than the point’s list index. This preserves gaps.

Label intervals adapt to chart width and date span using sensible day intervals such as:

```text
1, 2, 3, 5, 7, 14, 21, 30, 60, 90, 120, 180, 365, ...
```

The goal is readable labels without repeated or overcrowded dates.

### Monthly category analysis — implemented

Spending is defined as:

```text
expenses - reimbursements
```

Reimbursements are not a separate headline metric.

The Analysis page presents monthly spending and income category breakdowns with a tag filter. The month selector defaults to the current month and also offers an **All Time** option that aggregates the entire transaction history; the selection persists across sessions, and income-allocation progress rows only render for single-month selections. Reimbursements reduce net spending and are not a separate headline metric. Current-month Overview cards and period comparisons remain deferred.

### Currency conversion — implemented for monthly category analysis

Monthly spending and income analysis converts each transaction using the latest exchange rate on or before its transaction date. The full rate is preserved and only the final USD amount is rounded. Income allocations are the exception: expected and actual amounts are displayed in the income account's native currency.

Missing-rate fallback:

1. Query the requested date.
2. If unavailable, use the most recent prior available rate.
3. Keep the requested sequential date on the generated daily row.

When no rate exists on or before a transaction date, the entire Analysis page shows an error with the missing currency/date pairs and suggests rebuilding the daily tables. Partial category totals are not presented as complete.

## Google Sheets startup lifecycle — implemented

OAuth configuration, account gating, the Sheets-backed runtime repository, and daily-table reconciliation are implemented.

### Authentication refinement — implemented

- Restore the previous sign-in from a persisted auth session before any prompt: a still-valid Sheets access token is reused with no Google round trips at all, and an expired one is renewed through a single silent token request (no UI once the user has consented) pinned to the remembered account. Token requests that Google never answers are timed out — 20 seconds for silent requests, 5 minutes for interactive consent — so a wedged request can never freeze startup or leave sign-in events silently swallowed.
- Wait up to 5 seconds for silent browser-session restoration (One Tap) before showing interactive sign-in; One Tap only runs when there is no persisted session to restore or its silent renewal failed.
- Attempt Sheets-scope authorization silently after account restoration; non-interactive token requests never show UI — they fail so startup can distinguish "needs interaction" from "silently authorized".
- Preload the Google Identity Services script in the host page alongside the Flutter engine so the sign-in SDK is ready before the app boots; the app polls for the SDK's globals and injects the script itself if the preload never lands.
- Combine account restoration and Sheets authorization as early as the platform permits.
- Provide explicit account switching/sign-out.
- Show state-specific messages for restoration, sign-in, Sheets consent, data loading, unauthorized accounts, and configuration errors.

Normal production startup will be:

1. Restore the persisted auth session: reuse its access token when still valid for the configured scope, or renew it silently when expired.
2. When nothing can be restored, attempt silent Google OAuth (One Tap), and if needed show interactive Google sign-in/consent.
3. Validate the account against the configured allowed email — including the remembered account of a restored session, which is discarded when it no longer matches.
4. Reject unauthorized accounts before any Sheets request.
5. Load and validate source and daily tables.
6. When the Sheets API denies access to the configured spreadsheet (HTTP 403/404 — the per-file grant is missing or was revoked), show the spreadsheet connection state instead of an error, and connect through Google's file picker.
7. Run the launch daily-table maintenance against the loaded snapshot through yesterday (see below).
8. Show the main app only after the initial snapshot is consistent.

### Per-file spreadsheet access — implemented

The app requests the `drive.file` scope, not the account-wide `spreadsheets` scope, so an access token can only ever reach the one spreadsheet connected to the app — the security boundary becomes the file itself rather than a promise about token handling. A spreadsheet is connected exactly once per (user, file, Cloud project): the gate opens Google's own picker dialog (spreadsheets-only list view, OAuth token plus the Cloud project number derived from the client ID), the user picks the file, and Google records the grant server-side. The picked ID must match the configured `spreadsheetId`; picking anything else shows an error and keeps the state. The picker lives behind a conditional import with a small host-page helper in `web/index.html`, and loads the Google API loader on demand.

Reconnecting is needed only when the app's access is revoked in the user's Google Account settings, the OAuth client (Cloud project) changes, or the app is pointed at a different spreadsheet. Sign-out, new browsers, cleared browser storage, and ordinary token expiry do not affect the grant, which lives at Google — not in the browser. When a connection is missing, the app detects the Sheets API's access-denied response on the initial load and offers the picker again, so recovery is a one-step flow.

### Persisted auth session — implemented

After the first successful Sheets authorization, the app remembers the account email, the authorized scope, the access token, and its expiry in browser storage under the versioned record `accountable.auth_session.v1` (schema version 2). The remembered email was verified by a Google ID token when the session was established; token renewal is pinned to that account, a stored token is only reused while more than a minute of validity remains **and** the configuration still requests the same scope, and an HTTP 401 discards it and forces a fresh silent request. Signing out clears the record, as does a remembered account that no longer matches the configured allowed email.

The access token is short-lived (about an hour), scoped to the single connected spreadsheet via `drive.file`, and cannot mint new tokens — the worst case for a token read from browser storage is access to exactly the data the app legitimately uses, expiring within the hour. This is the standard single-page-app pattern; it trades that bounded exposure for eliminating the One Tap handshake (and its cooldown flakiness) from every returning launch.

Launch daily-table maintenance is a two-tier pass chosen by the caller:

- **Catch-up (the common path)** appends only the days after the daily-processed-through checkpoint. When the checkpoint is current it reads, writes, and computes nothing beyond the structural baseline check; when a new day is pending it fetches that day's provider rates with one range request, appends the missing change-point rows, advances the checkpoint, and adopts the appended rows into the in-memory snapshot without re-reading the spreadsheet. The provider fetch runs concurrently with the stored-row-ID scan, the three daily-table appends are issued together, and the checkpoint advances with one batched metadata write — a pending day costs three round trips of wall-clock time instead of seven. The structural baseline check (which offers the explicit rebuild dialog) still runs even when the checkpoint is current.
- **Full reconcile (repair path)** recomputes the entire history and replaces derived rows whose values changed. It runs when a write dated on or before the checkpoint was saved (a backdated write), after transaction migration, and from explicit repair flows. Manual data refreshes download fresh source data first and then run the cheap catch-up pass.

Daily-table maintenance is idempotent:

- Daily row IDs are deterministic.
- Existing IDs are checked before insertion, not only the latest date.
- Transaction writes, outbox recovery, and daily-table writes use a same-origin cross-tab lock. Other devices are not coordinated.
- If maintenance fails, source transactions remain unchanged and the next startup or refresh retries the derived-data work.
- UTC is used for retrieval timestamps; daily dates use the user's local calendar date.
- Maintenance passes return the final derived-table state so the app adopts the outcome locally instead of re-downloading every table; if a pass cannot fully describe the stored tail (an interrupted earlier append), the app re-reads instead of adopting.

If no transactions remain, reconciliation clears the three derived daily tables while preserving source tables and manual valuations.

**Self-healing scope:** the full reconcile pass detects direct transaction additions, edits, and deletions made in Google Sheets. It no longer runs on every launch — launches use catch-up — so a direct Sheets edit to processed history is repaired by saving a backdated write in the app or by choosing Settings → Rebuild daily tables. Structural problems (a missing baseline) still surface automatically at launch. Transaction saves re-read nothing: validation runs against the session snapshot and appended rows merge locally, so a transaction added from another device mid-session is only seen at the next load.

## Google Sheets writes — partially implemented

- New transactions append one row through the Sheets-backed repository.
- After appending, the repository merges the new rows into the cached snapshot locally; saving re-reads nothing.
- Write validation enforces account lifetime boundaries before any transaction rows are written.
- Editing and deletion are deferred.
- Manual full rebuild is available from Settings after explicit confirmation.
- Full rebuild replaces all rows in `DailyExchangeRates`, `DailyAccountBalances`, and `DailyNetWorth` with freshly calculated results.
- After rebuilding, only those three daily tables are reloaded.
- Transaction refresh is a separate full-table pull.

## Deferred backend alternatives

The current implementation supports local CSV fixtures and direct Google Sheets access only. A future backend alternative may be evaluated separately, but it is intentionally not part of this codebase or runtime configuration. Any future alternative must preserve the repository interfaces and be designed with explicit authentication, authorization, CORS, abuse protection, and quota behavior before implementation.

## Future account visibility

Keep all accounts available for calculations and historical analysis, but later add UI visibility metadata to `Accounts`:

```text
show_in_app,is_favorite,display_order
```

Planned behavior:

- Dashboard shows favorites by default.
- Forms show favorites first, with an expandable all-accounts option.
- Accounts page shows favorites first and supports all accounts.
- Analysis can select any account.
- Daily calculations include all open accounts regardless of UI visibility.
- Multiple Wise currency balances remain separate accounts and may later use provider/group metadata.

This is deferred until after the current migration work.

## Planned: modifiable base currency

The base currency will become a user-configurable Settings option. Source-of-truth data remains in original currencies:

- `Transactions` amounts remain in their account currencies.
- `Accounts` opening balances remain in their account currencies.
- `DailyManualValuations` remain in their account currencies.

Changing the base currency will require:

1. Add an `AppSettings` table with one `base_currency_id` value.
2. Load the setting into `AppDataSnapshot` and expose it in Settings.
3. Validate the selected ID against `Currencies`.
4. Generalize USD-specific derived values such as `rate_to_usd` to base-currency-neutral fields; account USD values are derived from native balances.
5. Update parsers, serializers, daily maintenance, analysis, charts, income allocation displays, fixtures, and documentation.
6. Rebuild `DailyExchangeRates`, `DailyAccountBalances`, and `DailyNetWorth` from source-of-truth data after a base-currency change.
7. Generate rates using the configured base currency, including a rate of 1 for the base currency itself.
8. Stage and safely replace all derived tables so a failed rebuild cannot leave mixed base currencies.
9. Record the active base currency and rebuild timestamp with derived data.
10. Add migration and regression tests for changing between supported currencies, missing historical rates, failed rebuilds, and repeated changes.

Income-allocation amounts remain in the referenced income account's native currency; only their category-analysis progress display changes if a configurable base currency is introduced.

Historical exchange-rate provider revisions or unavailable dates may cause rebuilt derived values to differ from prior materialized values.

## Planned: instant transaction capture during startup

The app will support transaction entry before Google authentication and full Sheets initialization finish.

### Cached form snapshot

The browser will persist only the tables needed to render transaction forms:

- Accounts
- Categories
- Currencies
- Tags
- TransactionTemplates
- DisplayPreferences

It will not persist Transactions, TransactionsToMigrate, daily tables, manual valuations, exchange rates, or other financial history.

The snapshot is stored in browser storage under a separate versioned record and is atomically overwritten after every successful synchronization with the active data source. It includes `schema_version`, `saved_at`, and `data_source` metadata. Access tokens live only in the separate, short-lived persisted auth session described above.

### Cached full dataset — implemented

After every successful Sheets synchronization (startup sync, swipe-down refresh, outbox flush, and form-snapshot refreshes), the app also persists the **complete** runtime dataset — every table including Transactions, the three daily tables, manual valuations, income allocations, achievements, and metadata — as CSV strings under a versioned browser-storage record (`accountable.data_snapshot.v1`). The row formats are exactly the ones the Sheets write paths produce, and parsing back goes through the same model parsers the CSV data source uses, so a cached round trip is equivalent to a fresh read; a test asserts the canonical round trip reproduces the identical tables.

On startup the app prefers the cached full dataset: it paints the app instantly with the complete ledger and daily history while authentication and the Sheets sync continue in the background. A cache that no longer parses (corrupt, outdated schema) falls back to the form snapshot, and a first launch with no cache keeps today's form-only startup. Because the cached startup repository carries the full ledger, transactions entered during the sync window are validated against complete account lifetimes — including the closing-balance rule — before being queued, matching the online validation exactly.

### Background sync indicator — implemented

Whenever data is being loaded from Sheets, the app shows a thin indeterminate progress bar across the top of the content with a small "Syncing…" indicator beside it. This covers both the background sync at startup (while cached data is displayed) and the swipe-down refresh, which previously showed the bar alone.

### Restricted startup mode

The normal responsive shell remains visible while initialization is pending:

- The same navigation destinations remain visible but disabled.
- Page layouts and headings remain structurally present.
- With a cached full dataset the transactions page shows the complete ledger immediately; without one, each page shows loading indicators instead of financial data.
- The only active app action is `Add Transaction`.
- Cached data supplies account/category/tag/template selectors when available.
- If no cached snapshot exists, the transaction form waits for the required tables.
- Only transactions entered during this period may appear in the temporary pending list.

While the background sync runs, the top progress bar and "Syncing…" indicator are shown over the cached content; if sign-in or authorization needs attention, they are hidden in favor of the corresponding call to action.

### Pending transaction outbox

Transactions entered before initialization are saved to a separate browser outbox. Each item includes its transaction ID, transaction data, batch ID, creation time, status, and last error. Transfer-plus-fee transactions share a batch ID and remain atomic.

Outbox upload and recovery use a same-origin cross-tab write lock. Concurrent writes from other devices are not coordinated and are outside the supported single-writer model.

The outbox lifecycle is:

```text
validate locally → save atomically → show Pending upload → authenticate → batch upload → verify → remove
```

New IDs are generated before queueing and never changed. Items are removed only after the write is confirmed and the source data contains the submitted IDs.

Ambiguous network failures are not retried automatically. The UI marks the batch `Upload uncertain`; manual recovery reloads Transactions, removes IDs already present, and retries only confirmed-absent IDs.

The outbox carries appends only. Edits and deletions are online-only writes — they never enter the outbox — and the outbox is always empty once the app is online (initialization flushes it before the transition), so a transaction is never editable while its upload is pending.

Recovery compares canonical transaction contents as well as IDs. Matching rows are acknowledged; a same-ID row with different contents is reported as a conflict and never overwritten. An `uploading` batch found after restart is treated as uncertain. A batch is removed only after a fresh reload confirms every row.

Recovery compares canonical transaction contents as well as IDs. A matching row is acknowledged, a same-ID row with different contents is reported as a conflict, and only confirmed-absent rows may be retried by explicit user action. An `uploading` batch found after restart is treated as uncertain. A batch is removed only after a fresh reload confirms all rows.

### Initialization concurrency

A single startup coordinator owns initialization, synchronization, sign-in transitions, and outbox flushing:

- Only one initialization runs at a time.
- Only one outbox flush runs at a time.
- Form submission during initialization always writes to the outbox.
- New entries during a flush wait for the next flush.
- Snapshot replacement never modifies the outbox.
- Sign-in prompts are deferred while a transaction form is active.
- After a form is submitted or cancelled, a failed silent sign-in can show an active `Sign in to sync` action.
- Users may dismiss sign-in and continue local pending entry.

### Debug startup scenarios

`assets/config.json` will support one debug-only option:

```json
"debug_startup_scenario": "off"
```

Supported scenarios include:

- `off`
- `delay_auto_sign_in`
- `auto_sign_in_failure`
- `delay_and_auto_sign_in_failure`
- `sheets_authorization_failure`
- `data_load_failure`

Scenarios are honored only in debug mode. Any non-`off` scenario in release mode is a configuration error. Delay scenarios use a deterministic 10-second delay. Automated tests can inject scenarios without modifying the committed configuration.

## Deferred functionality

- Transaction editing.
- Transaction deletion.
- Current-month spending and income cards.
- Spending and income category breakdowns.
- Period comparisons.
- Optional transaction-form defaults managed alongside display preferences.
- Budget groups, monthly limits, and account-transfer goals.
- Loans, investments, non-forex units, investment rates, and loan-interest modeling.
- Detailed investment holdings and valuation.
- Dark theme.
- Lazy/selective loading optimization.

## Data validation dependency graph

Current parser dependencies form a directed acyclic graph:

```text
Currencies → Accounts → Transactions
Currencies → DailyAccountBalances
Currencies → DailyNetWorth
Currencies + DailyNetWorth → Achievements
Accounts + Currencies → DailyManualValuations
```

A dependent table is not parsed when any dependency has validation errors. Valid independent tables continue to be checked. Future dependency additions should use the cycle detector; circular dependencies are rejected rather than silently recursed.

## Data validation failure behavior

- Validation runs at the repository/data boundary for every initial load and refresh.
- Duplicate IDs and natural keys are checked across whole tables, including row-by-row error collection; duplicate rows block snapshot loading.
- The app does not remain usable with validation errors.
- A full-screen validation page replaces the current content immediately when a refresh fails.
- Errors are grouped by table with concise messages and table/row/field locations.
- Repeated identical errors are collapsed into one item with row numbers; after the first three rows, the UI reports how many additional rows share the error.
- Valid rows are parsed and retained during validation collection, while the app remains blocked until all validation errors are resolved.
- Technical parser/API details are available in an expandable section.
- `Reload data` retries source loading and validation.

## Testing policy

- OAuth live testing is excluded from automated tests; it remains a manual smoke test.
- Financial calculations require unit tests for rounding, currency conversion, signed balances, transaction effects, daily aggregation, and retry/idempotency behavior.
- Google Sheets API calls are tested through deterministic fake clients.
- Rebuild and catch-up tests include partial-write failures and retry behavior.
- Every production bug must add a regression test before the fix is considered complete.
- Run [`tool/check_coverage.sh`](./tool/check_coverage.sh) regularly for the aggregate application gate and its explicitly listed per-file financial gate (80% application logic; 90% for those selected financial files).
- Run [`tool/analyze_financial_coverage.sh`](./tool/analyze_financial_coverage.sh) to measure isolated transactions, history/valuation, analysis, milestones, migration, and persistence/outbox flows. It enforces 95% line coverage per financial target file and shared financial adapter, never one blended percentage; branch coverage is reported separately. Relevant workflow UI sources are shown separately from the financial-logic floor.

## Verification checklist

### Data and calculations

- [ ] All runtime CSV tables parse into typed models.
- [ ] Missing transaction-side values remain `null`.
- [ ] Transaction type validation matches the table above.
- [ ] Date ranges include both boundaries.
- [ ] Current net worth uses the latest daily net-worth row.
- [ ] Missing net worth displays `Unavailable`.
- [ ] Overview accounts use current ledger balances.
- [ ] Analysis accounts use daily values.
- [ ] Closed accounts stop on their inclusive closing date.
- [ ] Missing daily dates are warned about and not interpolated.
- [ ] Chart x-axis preserves real date gaps and uses readable intervals.

### UI

- [ ] Dashboard is the initial section.
- [ ] Compact navigation uses the bottom navigation bar.
- [ ] Wider navigation uses the navigation rail.
- [ ] Transactions support all agreed filters.
- [ ] Add Transaction supports all four transaction types.
- [ ] Description and tag are mandatory for new entries.
- [ ] Analysis shows both daily chart types.
- [ ] Analysis controls remain usable at mobile width.

### Sheets integration

- [ ] Silent OAuth is attempted first.
- [ ] Unauthorized accounts are rejected before Sheets access.
- [ ] OAuth uses the authorized localhost port 9000 during development.
- [ ] Daily freshness checks read only date columns.
- [ ] Catch-up is idempotent: its independent requests run concurrently, and the checkpoint only advances after every append settles.
- [ ] Transaction append is row-based.
- [ ] Full rebuild requires confirmation.
- [ ] Rebuilt daily tables are reloaded independently.
