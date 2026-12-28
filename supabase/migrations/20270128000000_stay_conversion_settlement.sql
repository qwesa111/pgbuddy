-- Superseded before deployment by 20270129000000_simplified_stay_type_conversion.sql.
-- Keep this migration ID as a no-op; the replacement keeps UNIQUE(stay_id),
-- stores conversion history on the request row, and updates one agreement in place.
select 1;
