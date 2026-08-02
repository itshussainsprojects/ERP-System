# RPT_LOW_STOCK_SUMMARY — Reorder Alert Report (Oracle Reports Builder 14.1.2.0.0)

## Data model
Parameters: `:P_WAREHOUSE_ID` (optional, NULL = all warehouses), `:P_DATE_FROM`, `:P_DATE_TO` (filter on `raised_on`).

```sql
SELECT warehouse_id, warehouse_name, sku_code, product_name,
       qty_on_hand, reorder_level, suggested_reorder_qty, raised_on
FROM   vw_open_reorder_alerts
WHERE  (:P_WAREHOUSE_ID IS NULL OR warehouse_id = :P_WAREHOUSE_ID)
AND    raised_on BETWEEN NVL(:P_DATE_FROM, raised_on) AND NVL(:P_DATE_TO, raised_on)
ORDER BY warehouse_name, sku_code;
```

This is literally `vw_open_reorder_alerts` (see [04_views_reports.sql](../sql/04_views_reports.sql)) rendered as a management report — the view does the work, the report just formats and prints it. Cheap to build, high resume value.

## Layout (Report Wizard: Group Above, one group per warehouse)
- Group header: warehouse name.
- Detail rows: SKU | Product | Qty on Hand | Reorder Level | Suggested Reorder Qty | Alert Raised On.
- Group footer: subtotal — "N open alerts for this warehouse".
- Report footer: grand total open alerts across all warehouses in scope.
- Output format: PDF.

## Deliverable checklist status
- [x] Data model + layout spec (this file)
- [ ] `.rdf` source — requires Reports Builder install
- [ ] PDF output sample — see [samples/](samples/) (generate after running the seed/demo script)

## README note: Reports vs APEX dashboards — when to use which
- **Reports Builder** → fixed-layout, printable/archivable documents: a PO that needs a signature, a monthly management summary handed to a warehouse manager who wants a PDF, not a link.
- **APEX** → live, interactive, filterable exploration: click a row, drill into an order, watch numbers change as stock moves. Same underlying views/tables power both — Reports snapshots them, APEX lets you poke at them live.
