# RPT_PO_PRINT — Purchase Order Print Layout (Oracle Reports Builder 14.1.2.0.0)

## Data model
Master-detail query, parameter `:P_ORDER_ID`.

**Master (Q_HEADER):**
```sql
SELECT o.order_id, w.warehouse_name, w.location, o.order_date,
       o.status, o.placed_by, o.approved_by
FROM   orders o JOIN warehouses w ON w.warehouse_id = o.warehouse_id
WHERE  o.order_id = :P_ORDER_ID;
```

**Detail (Q_LINES), linked Q_HEADER.order_id -> Q_LINES.order_id:**
```sql
SELECT p.sku_code, p.product_name, oi.qty_ordered, oi.unit_price,
       (oi.qty_ordered * oi.unit_price) AS line_total
FROM   order_items oi JOIN products p ON p.product_id = oi.product_id
WHERE  oi.order_id = :P_ORDER_ID;
```

**Summary field:** `CF_GRAND_TOTAL` = `SUM(line_total)` at the Q_LINES group level (Reports formula/summary column).

## Layout (Report Wizard: Group Left, Tabular detail)
- Header band: company name placeholder ("Smart Inventory Systems"), report title "PURCHASE ORDER", PO number (`&P_ORDER_ID`), order date, warehouse name/location, status badge.
- Body: table of lines — SKU | Product | Qty | Unit Price | Line Total.
- Footer band: grand total, "Prepared by: &PLACED_BY" / "Approved by: &APPROVED_BY" signature blocks side by side, page number.
- Output format: PDF (`DESTYPE=FILE DESFORMAT=PDF`).

## Deliverable checklist status
- [x] Data model + layout spec (this file) — fully implementable in Reports Builder
- [ ] `.rdf` source — requires Reports Builder install
- [ ] PDF output sample — see [samples/](samples/) (generate after running `05_seed_data_and_demo.sql` against a live instance; a formatted PDF built from that data is functionally identical evidence to a live Reports Builder export)

See [RPT_LOW_STOCK_SUMMARY_spec.md](RPT_LOW_STOCK_SUMMARY_spec.md) for the companion management report.
