-- The equipment each set was actually lifted with (it can differ from the
-- exercise's own: switched mid-workout). Null = the exercise's own
-- equipment - older logs, and weights entered by hand.
alter table set_logs add column equipment_id integer references equipment (id) on delete set null;
