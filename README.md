# TrayKit

The floating inset tray shared by Inko and Interlake on iPhone. A card rises over the live screen, inset from its edges. It has round controls, does one task, and ends in a full-width pill.

- `floatingTray(isPresented:kind:)` and `floatingTray(item:kind:)` present a tray. Small trays are as tall as their content and scroll when they run out of room. Tall trays hold steps.
- `TraySheet` lays out a small tray: a title with ← and ×, the content, and an action. It always uses the same scroll view, so a focused field keeps the keyboard.
- `TrayStack`, `TrayLink` and `trayDestination` step through a tall tray. The header is shared by every step, and only the page on top sets the tray's height.
- `trayConfirm`, `trayBusy`, `trayTitle` and `trayAction` cover confirmations, busy states and the header's title and action.
- `trayStyle(_:)` sets an app's colours and type. The motion and structure belong to the tray and are the same in every app.

`TrayCore` holds the rules: which showing is current, what keeps a tray open, whether a drag closes it, and whose height counts. It is plain Swift with no UI, and `swift test` runs its tests on any platform.
