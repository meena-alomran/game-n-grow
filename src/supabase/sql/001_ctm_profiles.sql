-- =============================================================================
-- 001_ctm_profiles.sql          Spectropica: Care Team Member (CTM) profiles
-- STATUS: PROPOSED. Not applied to any database. Review before running.
--
-- Run in: Supabase dashboard > SQL Editor, as the default (postgres) role.
-- Rollback: 001_ctm_profiles.rollback.sql
-- Checks:   001_ctm_profiles.tests.md  (run AFTER this script)
--
-- What this creates
--   public.ctm_profiles   one row per CTM (id = the Supabase Auth user id)
--   public.ctm_profiles_set_updated_at()  trigger function keeping updated_at correct
--                         (named specifically: a different public.set_updated_at()
--                         already exists and is used by game_settings; it is NOT touched)
--
-- What this deliberately does NOT do
--   * No email, no password, no verified-status column: those live in auth.users.
--   * No trigger on auth.users and no SECURITY DEFINER function (Supabase docs
--     warn a failing trigger there can block all sign-ups). The app inserts the
--     profile row itself, under RLS.
--   * Does not touch game_runs or game_settings.
--
-- Design notes
--   * Least privilege: all table privileges are revoked from anon/authenticated,
--     then only what the app needs is granted back, per column. RLS then limits
--     rows to the caller's own. Both layers must allow an action for it to work.
--   * The client may NOT set terms_accepted_at, deletion_scheduled_at,
--     created_at or updated_at (no column privilege); the database sets them.
--   * No DELETE privilege or policy: account deletion will be a separate,
--     guarded flow (30-day grace period per the SRS), not a client-side delete.
-- =============================================================================

-- PRECHECK (read-only). Run this alone first; both values must be NULL / empty.
--   select to_regclass('public.ctm_profiles');
--   select proname from pg_proc
--    where pronamespace = 'public'::regnamespace and proname = 'ctm_profiles_set_updated_at';

begin;

-- -----------------------------------------------------------------------------
-- Table
-- -----------------------------------------------------------------------------
create table public.ctm_profiles (
  -- Same id as the Auth user. ON DELETE CASCADE is the pattern Supabase documents
  -- for profile tables: the profile is the CTM's own data. (Learner data will
  -- reference this table with RESTRICT later, so deleting a CTM cannot delete a
  -- learner; see DATA_MODEL.md.)
  id                    uuid primary key references auth.users (id) on delete cascade,

  display_name          text        not null,
  avatar_key            text        not null,

  -- Which terms the CTM accepted, and when (server clock, not client-supplied).
  terms_version         text        not null,
  terms_accepted_at     timestamptz not null default now(),

  -- SRS: 30-day grace period before deletion. Column only; no purge job yet.
  deletion_scheduled_at timestamptz,

  created_at            timestamptz not null default now(),
  updated_at            timestamptz not null default now(),

  constraint ctm_profiles_display_name_chk
    check (
      display_name = btrim(display_name)                    -- no leading/trailing spaces
      and char_length(display_name) between 1 and 50
      and display_name !~ '[[:cntrl:]]'                     -- no control characters
    ),
  constraint ctm_profiles_avatar_key_chk
    check (avatar_key ~ '^[a-z0-9_]{1,32}$'),                -- the app offers bundled avatars only
  constraint ctm_profiles_terms_version_chk
    check (char_length(terms_version) between 1 and 32)
);

comment on table public.ctm_profiles is
  'Care Team Member profile. id = auth.users.id. Email/password/verified-status live in auth.users, not here.';

-- -----------------------------------------------------------------------------
-- Row Level Security: on, and nothing is allowed until a policy says so.
-- -----------------------------------------------------------------------------
alter table public.ctm_profiles enable row level security;

-- -----------------------------------------------------------------------------
-- Privileges (column level). Supabase gives anon/authenticated broad default
-- privileges on new public tables, and adding policies does not remove them,
-- so revoke first and grant back only what is needed.
-- service_role is intentionally left as it is (never used by the app).
-- -----------------------------------------------------------------------------
revoke all on table public.ctm_profiles from anon, authenticated;

grant select on public.ctm_profiles to authenticated;
grant insert (id, display_name, avatar_key, terms_version) on public.ctm_profiles to authenticated;
grant update (display_name, avatar_key) on public.ctm_profiles to authenticated;
-- No grants to anon. No DELETE for anyone.

-- -----------------------------------------------------------------------------
-- Policies (all "to authenticated"; (select auth.uid()) is the form Supabase
-- recommends for performance, evaluated once per statement).
-- -----------------------------------------------------------------------------
create policy ctm_profiles_select_own
  on public.ctm_profiles
  for select
  to authenticated
  using (id = (select auth.uid()));

-- Anonymous Supabase users (used later for paired devices) also get the
-- "authenticated" role, so profile creation explicitly refuses them. The
-- is_anonymous claim name comes from the Supabase anonymous-sign-in docs and
-- must be re-verified when anonymous sign-ins are first enabled (they are OFF now).
create policy ctm_profiles_insert_own
  on public.ctm_profiles
  for insert
  to authenticated
  with check (
    id = (select auth.uid())
    and not coalesce(((select auth.jwt()) ->> 'is_anonymous')::boolean, false)
  );

create policy ctm_profiles_update_own
  on public.ctm_profiles
  for update
  to authenticated
  using (id = (select auth.uid()))
  with check (id = (select auth.uid()));

-- No delete policy (and no delete privilege): deletion is not a client action.

-- -----------------------------------------------------------------------------
-- updated_at maintenance
-- SECURITY INVOKER, empty search_path (every name is schema-qualified), and not
-- executable through the API roles. The trigger still fires: EXECUTE on a
-- trigger function is checked when the trigger is created, not when it fires.
-- -----------------------------------------------------------------------------
create function public.ctm_profiles_set_updated_at()
returns trigger
language plpgsql
security invoker
set search_path = ''
as $$
begin
  new.updated_at := pg_catalog.now();
  return new;
end;
$$;

revoke execute on function public.ctm_profiles_set_updated_at() from public, anon, authenticated;

create trigger ctm_profiles_set_updated_at
  before update on public.ctm_profiles
  for each row
  execute function public.ctm_profiles_set_updated_at();

commit;
