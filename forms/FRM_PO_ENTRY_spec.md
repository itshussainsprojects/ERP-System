# FRM_PO_ENTRY — Purchase Order Entry (Oracle Forms 14.1.2.0.0)

Functional spec, fully implementable in Forms Builder. Written to the exact block/trigger/LOV level so it can be built or evaluated without a live install.

## Module properties
- Module name: `FRM_PO_ENTRY`
- Coordinate system: character, 80x30 canvas
- Connects via the same schema as `pkg_inventory` / `pkg_rbac`

## Block 1 — `ORDERS` (master, single-record)
Base table: `orders` (query/insert only through `pkg_inventory.place_order`, never direct DML).

| Item | Source | Properties |
|---|---|---|
| `WAREHOUSE_ID` | LOV `LOV_WAREHOUSE` | Required, List of Values (SKU/name style: id, name, location) |
| `ORDER_DATE` | `orders.order_date` | Default `SYSDATE`, Enabled = No (read-only display) |
| `STATUS` | `orders.status` | Default `'PLACED'`, Enabled = No |
| `PLACED_BY` | `orders.placed_by` | Default `:GLOBAL.APP_USERNAME` (set at login, see RBAC section) |

## Block 2 — `ORDER_ITEMS` (detail, multi-record allowed but demo uses 1 line)
Base table: `order_items`, relation `ORDERS -> ORDER_ITEMS` on `order_id`.

| Item | Source | Properties |
|---|---|---|
| `PRODUCT_ID` | LOV `LOV_PRODUCT` | Shows SKU + product name + **current qty_on_hand** (joined from `stock` filtered to the selected warehouse) so the buyer sees stock before ordering |
| `QTY_ORDERED` | `order_items.qty_ordered` | Required, numeric |
| `STOCK_STATUS_DISPLAY` | non-base-table, display-only | Filled by `POST-QUERY`/LOV trigger; canvas item colored red/yellow/green |

## Triggers

**`WHEN-VALIDATE-ITEM` on `QTY_ORDERED`**
```
IF :ORDER_ITEMS.QTY_ORDERED IS NULL OR :ORDER_ITEMS.QTY_ORDERED <= 0 THEN
    MESSAGE('Quantity must be greater than zero.');
    RAISE FORM_TRIGGER_FAILURE;
END IF;
```
Mirrors the DB check constraint on `order_items.qty_ordered`, but fails fast client-side.

**`WHEN-LIST-CHANGED` / post-LOV on `PRODUCT_ID`**
```
SELECT qty_on_hand INTO :ORDER_ITEMS.STOCK_STATUS_DISPLAY
FROM stock WHERE product_id = :ORDER_ITEMS.PRODUCT_ID
AND warehouse_id = :ORDERS.WAREHOUSE_ID;
```
Then `SET_ITEM_PROPERTY` to color the display item based on comparison against `products.reorder_level`.

**`WHEN-BUTTON-PRESSED` on `BTN_SUBMIT_ORDER`**
```
DECLARE
    v_order_id NUMBER;
BEGIN
    pkg_inventory.place_order(
        p_warehouse_id => :ORDERS.WAREHOUSE_ID,
        p_product_id   => :ORDER_ITEMS.PRODUCT_ID,
        p_qty          => :ORDER_ITEMS.QTY_ORDERED,
        p_order_id     => v_order_id,
        p_username     => :GLOBAL.APP_USERNAME
    );
    MESSAGE('Order #' || v_order_id || ' placed.');
    COMMIT_FORM;
EXCEPTION
    WHEN OTHERS THEN
        IF SQLCODE = -20001 THEN
            MESSAGE('Insufficient stock for this product.', ACKNOWLEDGE);
        ELSIF SQLCODE = -20010 THEN
            MESSAGE('You do not have permission to place orders.', ACKNOWLEDGE);
        ELSE
            MESSAGE('Order failed: ' || SQLERRM, ACKNOWLEDGE);
        END IF;
        RAISE FORM_TRIGGER_FAILURE;
END;
```
The form NEVER issues a raw `INSERT INTO orders` / `order_items` — every write goes through `pkg_inventory.place_order`, so the DB-level business rules (stock checks, RBAC) apply identically whether the write comes from Forms, APEX, or a script.

**`POST-QUERY`** on `ORDER_ITEMS` — recompute the stock-status color per line when browsing existing orders.

## LOVs
- `LOV_WAREHOUSE` — `SELECT warehouse_id, warehouse_name, location FROM warehouses WHERE active_flag = 'Y'`
- `LOV_PRODUCT` — `SELECT p.product_id, p.sku_code, p.product_name, s.qty_on_hand FROM products p JOIN stock s ON s.product_id = p.product_id WHERE p.active_flag = 'Y' AND s.warehouse_id = :ORDERS.WAREHOUSE_ID`
- `LOV_SUPPLIER` (read-only display) — populated from the selected product's `supplier_id`

## Deliverable checklist status
- [x] Functional spec (this file) — fully implementable, block/trigger/LOV level
- [ ] `.fmb` source — requires Forms Builder install (Oracle Cloud Developer Suite trial); not built in this environment
- [ ] Screenshot: PO entry screen with a filled line item
- [ ] Screenshot: insufficient-stock rejection alert
- [ ] Screenshot: approval screen with Approve/Reject buttons

See [FRM_PO_APPROVAL_spec.md](FRM_PO_APPROVAL_spec.md) for the companion approval workflow screen.
