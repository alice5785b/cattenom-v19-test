-- DIAGNOSTIC EN LECTURE SEULE — projet Supabase V19 uniquement
-- À coller dans SQL Editor et à exécuter AVANT la migration.
-- Ne modifie aucune donnée ni fonction.

-- 1) Définitions des fonctions dont la migration dépend.
select
  p.proname as function_name,
  pg_get_function_identity_arguments(p.oid) as arguments,
  pg_get_functiondef(p.oid) as definition
from pg_proc p
join pg_namespace n on n.oid = p.pronamespace
where n.nspname = 'public'
  and p.proname in (
    'admin_restore_regular_session',
    'admin_cancel_regular_session',
    'admin_session_identity',
    'v19_test_guard_locked_booking',
    'booking_is_open',
    'book_session',
    'admin_book_user',
    'get_upcoming_sessions',
    'v19_test_visible_sessions',
    'admin_session_overview'
  )
order by p.proname, arguments;

-- 2) Triggers actuellement installés sur bookings.
select
  t.tgname as trigger_name,
  pg_get_triggerdef(t.oid, true) as trigger_definition,
  p.proname as trigger_function,
  pg_get_functiondef(p.oid) as trigger_function_definition
from pg_trigger t
join pg_class c on c.oid = t.tgrelid
join pg_namespace n on n.oid = c.relnamespace
join pg_proc p on p.oid = t.tgfoid
where n.nspname = 'public'
  and c.relname = 'bookings'
  and not t.tgisinternal
order by t.tgname;

-- 3) Colonnes et contraintes des tables concernées.
select
  table_name,
  column_name,
  data_type,
  is_nullable
from information_schema.columns
where table_schema = 'public'
  and table_name in ('session_exceptions','bookings','booking_cancellations','allowed_users')
order by table_name, ordinal_position;

select
  conrelid::regclass as table_name,
  conname as constraint_name,
  pg_get_constraintdef(oid) as definition
from pg_constraint
where connamespace = 'public'::regnamespace
  and conrelid in (
    'public.session_exceptions'::regclass,
    'public.bookings'::regclass,
    'public.booking_cancellations'::regclass,
    'public.allowed_users'::regclass
  )
order by table_name::text, conname;
