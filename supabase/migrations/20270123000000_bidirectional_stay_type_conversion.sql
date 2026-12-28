-- Superseded before deployment by 20270129000000_simplified_stay_type_conversion.sql.
-- Keep this migration ID as a no-op so fresh installs cannot create a second
-- billing agreement or the legacy conversion-events table.
select 1;
