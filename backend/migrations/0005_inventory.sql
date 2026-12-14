-- Equipment becomes an inventory of physical pieces, and a set's weight a
-- build made of them (see CLAUDE.md, "The domain"):
--   handle   -> a bar or dumbbell handle: name, weight, how many
--   plate    -> one plate weight and how many plates (not pairs); fits =
--               the handles it goes on ([] = every handle, and loose)
--   dumbbell -> one fixed dumbbell weight and how many
-- Old barbells become handles (same id, so exercises and set logs keep
-- pointing at them) and their plates one shared pool (counted in plates:
-- pairs x 2, the most any barbell had); old sets of weights become fixed
-- dumbbells (x 2); bodyweight items go (bodyweight = an empty build).

-- The rebuild drops the old table, whose implicit delete fires every
-- `on delete set null` below: keep the references aside and put them back.
pragma defer_foreign_keys = on;

create table _kept_refs as
  select 'set' as tbl, id, equipment_id from set_logs where equipment_id is not null
  union all
  select 'exercise', id, equipment_id from workout_exercises where equipment_id is not null;

-- How an exercise holds the weight: balanced = one handle, the same plates
-- on both ends; pair = the same build in each hand; stack = anything held
-- as one (pieces in one hand or both hands together, all on one end of a
-- handle, a plate on the chest...).
alter table workout_exercises add column holding text not null default 'stack'
  check (holding in ('balanced', 'stack', 'pair'));

update workout_exercises set holding = case
  (select kind from equipment where id = workout_exercises.equipment_id)
  when 'barbell' then 'balanced'
  when 'weights' then case garmin_count when 2 then 'pair' else 'stack' end
  else 'stack' end;

-- The Garmin number is now always the load (one hand for a pair) times
-- garmin_count, which only a pair ever needed.
update workout_exercises set garmin_count = 1 where holding != 'pair';

-- What each set was built with. Null = logged before this (number only),
-- or a weight typed by hand (pieces only).
alter table set_logs add column holding text
  check (holding is null or holding in ('balanced', 'stack', 'pair'));
-- Weights: one end (balanced, and a pair on handles), one hand (a pair
-- without handles) or everything (stack).
alter table set_logs add column pieces text check (pieces is null or json_valid(pieces));

create table equipment_new (
  id integer primary key autoincrement,
  kind text not null check (kind in ('handle', 'plate', 'dumbbell')),
  name text not null default '' check (length(name) <= 100),
  weight real not null check (weight >= 0),
  count integer not null default 1 check (count between 1 and 50),
  fits text not null default '[]' check (json_valid(fits))
);

insert into equipment_new (id, kind, name, weight, count)
  select id, 'handle', name, coalesce(bar_weight, 0), 1 from equipment where kind = 'barbell';

insert into equipment_new (kind, weight, count)
  select 'plate', w, min(50, max(2 * pairs)) from (
    select json_extract(j.value, '$.weight') as w, json_extract(j.value, '$.pairs') as pairs
    from equipment e, json_each(e.plates) j where e.kind = 'barbell')
  group by w order by w desc;

insert into equipment_new (kind, weight, count)
  select 'dumbbell', w, 2 from (
    select j.value as w from equipment e, json_each(e.weights) j where e.kind = 'weights')
  group by w order by w;

drop table equipment;
alter table equipment_new rename to equipment;

create unique index equipment_handle_name_idx on equipment (name collate nocase) where kind = 'handle';

-- Back to the handles they pointed at; anything else (a set of weights,
-- bodyweight) had no handle.
update set_logs set equipment_id = (
  select r.equipment_id from _kept_refs r
  where r.tbl = 'set' and r.id = set_logs.id
    and r.equipment_id in (select id from equipment where kind = 'handle'));
update workout_exercises set equipment_id = (
  select r.equipment_id from _kept_refs r
  where r.tbl = 'exercise' and r.id = workout_exercises.id
    and r.equipment_id in (select id from equipment where kind = 'handle'));

drop table _kept_refs;
