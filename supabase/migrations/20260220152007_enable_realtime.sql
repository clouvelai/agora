-- Enable full replica identity for Realtime change events
alter table rounds  replica identity full;
alter table matches replica identity full;

-- Add tables to Supabase Realtime publication
alter publication supabase_realtime add table rounds;
alter publication supabase_realtime add table matches;
