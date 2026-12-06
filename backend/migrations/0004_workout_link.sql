-- A link that opens the workout in another app or site (e.g. the same
-- workout in Garmin Connect). Any URL scheme, so it isn't tied to one app;
-- '' = no link.
alter table workouts add column link text not null default '';
