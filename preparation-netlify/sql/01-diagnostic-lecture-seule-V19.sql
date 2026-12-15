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
    'admin_session_overview',
    'admin_move_regular_session',
    'cancel_booking',
    'admin_remove_user',
    'me_is_admin',
    'admin_session_attendees',
    'admin_session_cancellations',
    'admin_session_history'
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
order by conrelid::regclass::text, conname;


-- 4) RLS activé et politiques existantes sur les tables concernées.
select
  n.nspname as schema_name,
  c.relname as table_name,
  c.relrowsecurity as rls_enabled,
  c.relforcerowsecurity as rls_forced,
  coalesce(json_agg(json_build_object(
    'policy', p.polname,
    'command', p.polcmd,
    'roles', p.polroles,
    'using', pg_get_expr(p.polqual, p.polrelid),
    'with_check', pg_get_expr(p.polwithcheck, p.polrelid)
  )) filter (where p.polname is not null), '[]'::json) as policies
from pg_class c
join pg_namespace n on n.oid = c.relnamespace
left join pg_policy p on p.polrelid = c.oid
where n.nspname = 'public'
  and c.relname in ('session_exceptions','bookings','booking_cancellations','allowed_users','extra_sessions')
group by n.nspname, c.relname, c.relrowsecurity, c.relforcerowsecurity
order by c.relname;

-- 5) Droits de lecture/écriture des rôles utilisés par l'application.
select
  table_name,
  has_table_privilege('anon', 'public.' || table_name, 'SELECT') as anon_select,
  has_table_privilege('authenticated', 'public.' || table_name, 'SELECT') as auth_select,
  has_table_privilege('authenticated', 'public.' || table_name, 'INSERT') as auth_insert,
  has_table_privilege('authenticated', 'public.' || table_name, 'UPDATE') as auth_update,
  has_table_privilege('authenticated', 'public.' || table_name, 'DELETE') as auth_delete
from (values
  ('session_exceptions'),
  ('bookings'),
  ('booking_cancellations'),
  ('allowed_users'),
  ('extra_sessions')
) as t(table_name)
order by table_name;

-- 6) Droits EXECUTE des RPC utilisées pour annuler et rétablir.
select
  p.proname as function_name,
  pg_get_function_identity_arguments(p.oid) as arguments,
  has_function_privilege('anon', p.oid, 'EXECUTE') as anon_execute,
  has_function_privilege('authenticated', p.oid, 'EXECUTE') as authenticated_execute,
  pg_get_userbyid(p.proowner) as function_owner,
  p.prosecdef as security_definer
from pg_proc p
join pg_namespace n on n.oid = p.pronamespace
where n.nspname = 'public'
  and p.proname in (
    'admin_cancel_regular_session',
    'admin_restore_regular_session',
    'admin_move_regular_session',
    'admin_session_identity',
    'admin_list_cancelled_regular_sessions',
    'v19_test_cancelled_regular_sessions',
    'book_session',
    'cancel_booking',
    'admin_book_user',
    'admin_remove_user',
    'me_is_admin'
  )
order by p.proname, arguments;

-- 7) Vérifie que le projet connecté est bien le projet attendu.
select current_database() as database_name,
       current_user as sql_editor_role,
       current_setting('request.jwt.claim.role', true) as request_role;
