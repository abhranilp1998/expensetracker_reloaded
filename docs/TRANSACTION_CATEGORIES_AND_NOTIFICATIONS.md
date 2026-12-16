# Transaction categories and notifications

## Implemented behaviour

Transactions persist one of: Other, Food & dining, Groceries, Shopping,
Transport, Bills & utilities, Health, Entertainment. Financial direction
(expense/income) and confirmation/review status remain independent.

Recognition uses a small, local merchant vocabulary. It does not send SMS data
to a server or infer a spending category from the bank sender/template. Unknown
and ambiguous matches remain Other. Suggestions are heuristics, not accounting
advice; a merchant can sell products across several categories.

Priority: explicit transaction category (including Other), saved exact merchant
preference, built-in merchant match, Other. Manual entry notes are considered
only when no merchant is present. Merchant keys preserve Unicode letters and
numbers and normalise case, punctuation and spacing. They are exact keys, not
user-provided regular expressions.

In Add/Edit, select a category or Automatic. While editing a merchant transaction,
choose “Use this category for future transactions from this merchant” to save a
preference. Automatic with “Reset saved category for this merchant” removes that
preference. Existing transactions are not rewritten by preference changes; the
edited transaction is recalculated immediately. An explicit category survives
ordinary edits until Automatic is selected.

Schema v3 adds category and origin columns plus a separate category-rules table.
Migration from v1/v2 categorises existing rows in batches in a transaction without changing IDs,
amounts, direction, timestamps, review/deletion state, financial rules or dedupe
keys. New live SMS, inbox imports, manual entries and bulk inserts share the
repository recognition path. Imports do not post per-message notifications.

Home, Activity and Insights transaction cards use one light/dark category palette.
Insights now aggregates actual spending categories instead of merchant names.
Category icons and labels accompany colours; signed amounts retain expense/income
colours. Review styling uses an amber accent. Category and amount text have automated
contrast checks against the card backgrounds in both themes.

## Notification feasibility and implemented foundation

The pinned flutter_local_notifications 19.5.0 supports category-dependent accent
colours, text, icons, expanded text, lock-screen visibility, grouping and sounds.
This change implements category labels/accents, expense/income titles, amber review
styling, BigText expansion, private lock-screen visibility, a dedicated monochrome
receipt icon retained by resource shrinking, and deterministic SHA-256-based IDs
across foreground/background isolates. Review taps still open the review queue.
The existing notification toggle is checked fresh before posting. Confirmed
notifications still use the existing default app-opening behaviour.

The original `expense_tracker` channel is deliberately retained so existing user
sound, importance and mute settings continue to apply. On Android 8+, those
behaviours belong to the channel and the user controls them after creation. A
future sound-profile feature must explicitly explain and opt into separate
channels; changing a per-notification sound cannot override an existing channel.
The OS controls final appearance and heads-up delivery. An accent is not a promise
of a fully coloured notification background or an arbitrary Flutter widget layout.

Next useful customisation: a Settings preview, hide-amount/merchant controls,
explicit optional sound profiles, transaction-specific tap routing, and grouping
with a summary. These are not implemented in this change. Per-category status-bar
icons would require additional monochrome Android drawable assets; the shared
category icons currently apply to in-app cards and the picker, while notifications
use a single receipt small icon.

References:

- [Android notification channels](https://developer.android.com/develop/ui/compose/notifications/channels)
- [flutter_local_notifications 19.5.0](https://pub.dev/packages/flutter_local_notifications/versions/19.5.0)
- [Android custom notification layouts](https://developer.android.com/develop/ui/views/notifications/custom-notification)

## Validation and phone acceptance

CLI verification on 2026-12-14:

- `flutter test --no-pub --reporter expanded`: 233 passed, 16 optional rendering tests skipped.
- `flutter analyze --no-pub --no-fatal-infos`: passed; 44 existing informational diagnostics,
  no errors or warnings.
- Android build-tools 36.1.0 `aapt2 compile --dir android/app/src/main/res`:
  passed for the Android resources, including the notification icon and retention XML.
  This is a resource compilation check, not an APK build or device test.

Automated coverage includes recognition precedence, ambiguity, exact merchant
matching, Unicode keys, live/import deduplication, review exclusion from totals,
database reopening, v1/v2 upgrades, category corrections, light/dark cards,
text contrast, the edit picker, and notification plugin arguments and gating.

Before release, verify on a physical Android phone: a live bank SMS with the app
foreground/background/terminated, a saved merchant correction on the next SMS,
notification permission granted/denied, an already-muted channel, lock-screen
privacy, expanded text, small-icon rendering in a release build, and review-tap
routing. OS/device behaviour and a release APK are not established by widget tests.
