-- DIAGNOSTIC UNIQUE EN LECTURE SEULE — SUPABASE V19
-- Un seul SELECT = un seul tableau de résultat dans Supabase.
-- Ne modifie aucune donnée, fonction, politique ou permission.
-- Vérifie que le projet sélectionné dans Supabase est bien V19 avant exécution.

select jsonb_pretty(jsonb_build_object(
  'database', jsonb_build_object(
    'database_name', current_database(),
    'sql_editor_role', current_user,
    'request_role', current_setting('request.jwt.claim.role', true)
  ),
  'functions', (
    select coalesce(jsonb_agg(jsonb_build_object(
      'name', p.proname,
      'arguments', pg_get_function_identity_arguments(p.oid),
      'definition', pg_get_functiondef(p.oid)
    ) order by p.proname, pg_get_function_identity_arguments(p.oid)), '[]'::jsonb)
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public'
      and p.proname in (
        'admin_restore_regular_session','admin_cancel_regular_session',
        'admin_session_identity','v19_test_guard_locked_booking',
        'booking_is_open','book_session','admin_book_user',
        'get_upcoming_sessions','v19_test_visible_sessions',
        'admin_session_overview','admin_move_regular_session',
        'cancel_booking','admin_remove_user','me_is_admin',
        'admin_session_attendees','admin_session_cancellations',
        'admin_session_history'
      )
  ),
  'bookings_triggers', (
    select coalesce(jsonb_agg(jsonb_build_object(
      'trigger', t.tgname,
      'definition', pg_get_triggerdef(t.oid, true),
      'function', p.proname,
      'function_definition', pg_get_functiondef(p.oid)
    ) order by t.tgname), '[]'::jsonb)
    from pg_trigger t
    join pg_class c on c.oid = t.tgrelid
    join pg_namespace n on n.oid = c.relnamespace
    join pg_proc p on p.oid = t.tgfoid
    where n.nspname = 'public' and c.relname = 'bookings'
      and not t.tgisinternal
  ),
  'columns', (
    select coalesce(jsonb_agg(jsonb_build_object(
      'table', table_name, 'column', column_name,
      'type', data_type, 'nullable', is_nullable
    ) order by table_name, ordinal_position), '[]'::jsonb)
    from information_schema.columns
    where table_schema = 'public'
      and table_name in (
        'session_exceptions','bookings','booking_cancellations',
        'allowed_users','extra_sessions'
      )
  ),
  'constraints', (
    select coalesce(jsonb_agg(jsonb_build_object(
      'table', conrelid::regclass::text,
      'name', conname,
      'definition', pg_get_constraintdef(oid)
    ) order by conrelid::regclass::text, conname), '[]'::jsonb)
    from pg_constraint
    where connamespace = 'public'::regnamespace
      and conrelid in (
        to_regclass('public.session_exceptions'),
        to_regclass('public.bookings'),
        to_regclass('public.booking_cancellations'),
        to_regclass('public.allowed_users'),
        to_regclass('public.extra_sessions')
      )
  ),
  'rls_policies', (
    select coalesce(jsonb_agg(jsonb_build_object(
      'table', c.relname,
      'rls_enabled', c.relrowsecurity,
      'rls_forced', c.relforcerowsecurity,
      'policy', p.polname,
      'command', p.polcmd,
      'roles', p.polroles,
      'using', pg_get_expr(p.polqual, p.polrelid),
      'with_check', pg_get_expr(p.polwithcheck, p.polrelid)
    ) order by c.relname, p.polname), '[]'::jsonb)
    from pg_class c
    join pg_namespace n on n.oid = c.relnamespace
    left join pg_policy p on p.polrelid = c.oid
    where n.nspname = 'public'
      and c.relname in (
        'session_exceptions','bookings','booking_cancellations',
        'allowed_users','extra_sessions'
      )
  ),
  'table_privileges', (
    select coalesce(jsonb_agg(jsonb_build_object(
      'table', t.table_name,
      'anon_select', has_table_privilege('anon', 'public.' || t.table_name, 'SELECT'),
      'authenticated_select', has_table_privilege('authenticated', 'public.' || t.table_name, 'SELECT'),
      'authenticated_insert', has_table_privilege('authenticated', 'public.' || t.table_name, 'INSERT'),
      'authenticated_update', has_table_privilege('authenticated', 'public.' || t.table_name, 'UPDATE'),
      'authenticated_delete', has_table_privilege('authenticated', 'public.' || t.table_name, 'DELETE')
    ) order by t.table_name), '[]'::jsonb)
    from (values
      ('session_exceptions'),('bookings'),('booking_cancellations'),
      ('allowed_users'),('extra_sessions')
    ) as t(table_name)
  ),
  'rpc_privileges', (
    select coalesce(jsonb_agg(jsonb_build_object(
      'name', p.proname,
      'arguments', pg_get_function_identity_arguments(p.oid),
      'anon_execute', has_function_privilege('anon', p.oid, 'EXECUTE'),
      'authenticated_execute', has_function_privilege('authenticated', p.oid, 'EXECUTE'),
      'owner', pg_get_userbyid(p.proowner),
      'security_definer', p.prosecdef
    ) order by p.proname, pg_get_function_identity_arguments(p.oid)), '[]'::jsonb)
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public'
      and p.proname in (
        'admin_cancel_regular_session','admin_restore_regular_session',
        'admin_move_regular_session','admin_session_identity',
        'admin_list_cancelled_regular_sessions',
        'v19_test_cancelled_regular_sessions','book_session',
        'cancel_booking','admin_book_user','admin_remove_user','me_is_admin'
      )
  )
)) as diagnostic_complet;
