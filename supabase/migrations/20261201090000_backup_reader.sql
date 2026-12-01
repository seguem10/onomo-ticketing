-- Read-only account for the nightly backup copied to the NAS (pg_dump run
-- from the IT PC). It can read every table but change nothing.
-- It has no password: it cannot sign in until the administrator sets one
-- in the Supabase SQL editor:
--   alter role onomo_backup password '<mot de passe choisi>';
-- To disable the backup: alter role onomo_backup nologin;
begin;

do $$
begin
  if not exists (select 1 from pg_roles where rolname = 'onomo_backup') then
    -- bypassrls: a backup must see every row, not only the rows of a user.
    create role onomo_backup login bypassrls connection limit 2;
  end if;
end $$;

-- Read access to every table, view and sequence; nothing else.
grant pg_read_all_data to onomo_backup;
-- A backup never writes, and never runs for hours.
alter role onomo_backup set default_transaction_read_only = on;
alter role onomo_backup set statement_timeout = '30min';

commit;
