# Smart Inventory — Oracle APEX 26.1 App Spec

Page-by-page spec, fully implementable against the same schema `pkg_inventory` / `pkg_rbac` / `pkg_audit` power. No APEX workspace has been provisioned in this environment yet — this doc is the build blueprint; check items off in the [Deliverable checklist](#deliverable-checklist) as pages go live on apex.oracle.com.

## Page 0 — Login
- APEX built-in authentication scheme, or a custom scheme that authenticates against `app_users.username` (mapped 1:1 to APEX accounts).
- Post-login PL/SQL sets an application item `G_ROLE` from `app_users.role_id` — used by every page's Authorization Scheme.

## Page 1 — Dashboard (home)
- **Cards region:** total active SKUs (`COUNT(*) FROM products WHERE active_flag='Y'`), open alerts count (`COUNT(*) FROM vw_open_reorder_alerts`), total stock value (`SUM(qty_on_hand*unit_price)` joining `stock`/`products`), top warehouse by movement (from `vw_top_moving_products` joined to warehouse).
- **Chart 1:** line chart on `vw_monthly_consumption`, series per product, last 6 months.
- **Chart 2:** bar chart on `vw_top_moving_products`.
- **Interactive Report:** `vw_stock_health`, conditional formatting — row red when `stock_status = 'OUT OF STOCK'`, yellow when `'LOW STOCK'`.

## Page 2 — PO Entry
- Form region backed by a PL/SQL process calling `pkg_inventory.place_order(:P2_WAREHOUSE_ID, :P2_PRODUCT_ID, :P2_QTY, :v_order_id, :APP_USER)`.
- Select List `P2_PRODUCT_ID` shows SKU + name + live qty_on_hand (dynamic action refreshes on warehouse change).
- Same PL/SQL API as `FRM_PO_ENTRY` in Forms — both UIs share one write path.

## Page 3 — Approval Workspace
- Interactive Grid on `vw_order_summary WHERE status = 'PLACED'`.
- Row-level Approve/Reject buttons -> PL/SQL Dynamic Actions calling `pkg_inventory.approve_order` / `reject_order`.
- Page Authorization Scheme: `pkg_rbac.has_permission(:APP_USER, 'APPROVE_ORDER')`.

## Page 4 — Audit Trail Viewer
- Interactive Report on `audit_log` (searchable by table_name/record_pk/changed_by/date range).
- A second region: `order_status_history` rendered as a simple timeline (APEX Timeline region or a styled Classic Report ordered by `valid_from`) for a selected order — the visual version of the SCD Type 2 story.
- Page Authorization Scheme: `pkg_rbac.has_permission(:APP_USER, 'VIEW_AUDIT')`.

## Page 5 — Reports Launcher
- Buttons "Print PO" / "Low Stock Summary" that either embed the Reports Builder PDF output via `APEX_UTIL`/BLOB download, or (if Reports Server isn't available) render an APEX-native PDF printing region (Interactive Report → PDF) against the same `vw_open_reorder_alerts` / order data as a substitute — same underlying data as Module 2, different render path.

## Why this on top of Forms
Forms proves classic Developer Suite skills (the literal JD keyword match). APEX proves the same PL/SQL API can power a modern, shareable, single-URL demo — a recruiter clicks a link, no install needed. Both point at the exact same `pkg_inventory` / `pkg_rbac` calls, which is the point to make explicit in an interview: **one business-logic layer, multiple front ends.**

APEX 26.1 (GA May 2026) ships AI Interactive Reports and an AI Agents feature; evaluating (or at least trying) these on the Interactive Report in Page 1 is a good "I stay current" talking point even if not load-bearing to the core app.

## Deliverable checklist
- [x] Page-by-page spec (this file) — fully implementable
- [ ] APEX app exported (`.sql`) or built live on an APEX workspace
- [ ] Public/shareable link (apex.oracle.com Always Free tier)
- [ ] Screenshots: dashboard, PO entry, approval workspace, audit viewer — see [screenshots/](screenshots/)
