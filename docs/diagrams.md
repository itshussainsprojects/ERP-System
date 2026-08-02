# Diagrams

Both of these render directly on GitHub, no image export needed. They're built straight from the actual table definitions and package code in `sql/`, not drawn separately, so if the schema changes these should be updated to match.

## Schema

```mermaid
erDiagram
    WAREHOUSES ||--o{ STOCK : holds
    WAREHOUSES ||--o{ ORDERS : "ordered for"
    WAREHOUSES ||--o{ STOCK_TXN_LOG : "movement at"
    WAREHOUSES ||--o{ REORDER_ALERTS : "raised at"

    SUPPLIERS ||--o{ PRODUCTS : supplies

    PRODUCTS ||--o{ STOCK : "tracked as"
    PRODUCTS ||--o{ ORDER_ITEMS : "ordered as"
    PRODUCTS ||--o{ STOCK_TXN_LOG : "moved as"
    PRODUCTS ||--o{ REORDER_ALERTS : "flagged as"

    ORDERS ||--o{ ORDER_ITEMS : contains
    ORDERS ||--o{ STOCK_TXN_LOG : "receipts logged to"
    ORDERS ||--o{ ORDER_STATUS_HISTORY : "status tracked in"

    APP_ROLES ||--o{ APP_USERS : "assigned to"
    APP_ROLES ||--o{ APP_PERMISSIONS : grants

    WAREHOUSES {
        number warehouse_id PK
        varchar2 warehouse_name
        varchar2 location
        char active_flag
    }
    SUPPLIERS {
        number supplier_id PK
        varchar2 supplier_name
        number lead_time_days
    }
    PRODUCTS {
        number product_id PK
        varchar2 sku_code
        varchar2 product_name
        number supplier_id FK
        number unit_price
        number reorder_level
        number reorder_qty
    }
    STOCK {
        number product_id PK_FK
        number warehouse_id PK_FK
        number qty_on_hand
    }
    ORDERS {
        number order_id PK
        number warehouse_id FK
        date order_date
        varchar2 status
        varchar2 placed_by
        varchar2 approved_by
    }
    ORDER_ITEMS {
        number order_item_id PK
        number order_id FK
        number product_id FK
        number qty_ordered
        number unit_price
    }
    STOCK_TXN_LOG {
        number txn_id PK
        number product_id FK
        number warehouse_id FK
        varchar2 txn_type
        number qty
        number ref_order_id FK
    }
    REORDER_ALERTS {
        number alert_id PK
        number product_id FK
        number warehouse_id FK
        varchar2 status
    }
    ORDER_STATUS_HISTORY {
        number history_id PK
        number order_id "no FK, see note below"
        varchar2 status
        timestamp valid_from
        timestamp valid_to
    }
    APP_ROLES {
        number role_id PK
        varchar2 role_name
    }
    APP_USERS {
        number user_id PK
        varchar2 username
        number role_id FK
    }
    APP_PERMISSIONS {
        number permission_id PK
        number role_id FK
        varchar2 action_name
    }
```

`ORDER_STATUS_HISTORY.order_id` deliberately has no foreign key. It looks like it should reference `ORDERS`, and it did originally, but that caused a real deadlock (see the README). Same reasoning as `AUDIT_LOG`, which also isn't shown above since it's a generic log keyed to arbitrary tables by name and doesn't fit a normal ER relationship.

## Placing and approving an order

This is what actually happens, step by step, when someone calls `pkg_inventory.place_order` and then `approve_order`.

```mermaid
sequenceDiagram
    participant Caller as Caller (script / Forms / APEX)
    participant Inv as pkg_inventory
    participant RBAC as pkg_rbac
    participant DB as Oracle tables
    participant Trig as triggers
    participant Audit as pkg_audit

    Caller->>Inv: place_order(warehouse, product, qty, username)
    Inv->>RBAC: require_permission(username, 'PLACE_ORDER')
    RBAC-->>Inv: ok (or raises ORA-20010)
    Inv->>DB: insert into orders (status = PLACED)
    DB->>Trig: trg_audit_order_insert fires
    Trig->>Audit: log_change('ORDERS', ..., 'INSERT')
    Trig->>DB: insert into order_status_history (PLACED)
    Inv->>DB: insert into order_items
    Inv-->>Caller: order_id

    Caller->>Inv: approve_order(order_id, username)
    Inv->>RBAC: require_permission(username, 'APPROVE_ORDER')
    RBAC-->>Inv: ok (or raises ORA-20010)
    Inv->>DB: adjust_stock (RECEIPT) for each line
    DB->>Trig: trg_stock_low_alert (compound trigger)
    Trig->>DB: insert/resolve reorder_alerts as needed
    Inv->>DB: update orders set status = FULFILLED
    DB->>Trig: trg_audit_order_status fires
    Trig->>Audit: log_change('ORDERS', ..., 'UPDATE')
    Trig->>DB: close old order_status_history row, open new one
```
