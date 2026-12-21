-- Which rotation a workout belongs to (e.g. "Upper", "Lower"): each
-- rotation has its own next workout (GET /plan/next?rotation=...), so
-- workouts done in any order across rotations (lower-upper-upper) still
-- each advance their own. '' = no rotation label.
alter table workouts add column rotation text not null default '';
