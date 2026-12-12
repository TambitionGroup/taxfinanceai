# TaxFinanceAI R1 PWA — clickable prototype (synthetic)

Open `index.html` in any browser (no server, no network, no build). Resize the window or use the browser's device mode to see phone (bottom navigation), tablet and desktop (side navigation) layouts.

- Purpose: the Owner's look at layout, theme and interaction before UI implementation (FD-S3-001 rev 0.6 §14, OD-044, OD-047, CX-16). Not product code; nothing is saved; no data leaves the page.
- Data: synthetic companies "Maple Ridge Consulting Inc." and "Harbour Lane Studio Ltd." with invented figures. Account numbers show the last four digits only (OD-054).
- Logo: a placeholder mark drawn in the page; no real customer branding.
- Covered: Home, Worklist, Inbox (intake request progress), Approvals with the confirmation view, Banking (statement chain, reconciliation classes), Ledger (snapshots, correction requests, CPA adjustments), Records and reports, Settings and status (backup, storage, agent), company switching (view state cleared, logo and name change).
- Rules shown: a decision needs the confirmation view and a labelled button; swipe-like actions (defer, mark read) offer Undo; every state has a text label as well as a colour; the AI connection can be switched off in Settings and every view still works.
