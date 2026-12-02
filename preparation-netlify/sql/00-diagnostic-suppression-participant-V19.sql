-- V19 uniquement — diagnostic en lecture seule avant suppression définitive.
-- À exécuter dans le SQL Editor du projet uqyvfkjgitufaxmswjzv.
-- Ne modifie aucune donnée.

-- 1) Réservations sans nom disponible pour une future colonne snapshot.
select b.id, b.session_date, b.user_id, u.full_name, u.email
from public.bookings b
left join public.allowed_users u on u.id = b.user_id
where nullif(trim(u.full_name), '') is null
order by b.session_date, b.id;

-- 2) Réservations dont user_id est déjà NULL.
select id, session_date, status, position, created_at
from public.bookings
where user_id is null
order by session_date, created_at;

-- 3) Doublons participant / séance.
select session_date, user_id, count(*) as nb
from public.bookings
where user_id is not null
group by session_date, user_id
having count(*) > 1
order by session_date, user_id;

-- 4) Réservations futures, ventilées par séance et statut.
select session_date,
       count(*) filter (where status = 'booked') as booked,
       count(*) filter (where status = 'waitlist') as waitlist
from public.bookings
where session_date >= current_date
group by session_date
order by session_date;

-- 5) Contraintes FK réelles : noms, colonnes et règles ON DELETE.
select
  con.conname as constraint_name,
  src.relname as source_table,
  pg_get_constraintdef(con.oid) as definition
from pg_constraint con
join pg_class src on src.oid = con.conrelid
join pg_namespace ns on ns.oid = src.relnamespace
where con.contype = 'f'
  and ns.nspname = 'public'
  and (
    src.relname in ('bookings', 'extra_sessions', 'booking_cancellations')
    or con.confrelid = 'public.allowed_users'::regclass
  )
order by src.relname, con.conname;

-- 6) Colonnes des tables concernées.
select table_name, ordinal_position, column_name, data_type, is_nullable
from information_schema.columns
where table_schema = 'public'
  and table_name in ('allowed_users','bookings','booking_cancellations','extra_sessions')
order by table_name, ordinal_position;

-- 7) Signatures exactes des fonctions métier (arguments et type de retour).
select
  p.proname,
  pg_get_function_identity_arguments(p.oid) as arguments,
  pg_get_function_result(p.oid) as result,
  p.prosecdef as security_definer,
  pg_get_functiondef(p.oid) as definition
from pg_proc p
join pg_namespace n on n.oid = p.pronamespace
where n.nspname = 'public'
  and p.proname in (
    'admin_session_attendees',
    'admin_session_detail',
    'session_participants',
    'book_session',
    'admin_book_user',
    'admin_remove_user',
    'cancel_booking',
    'resequence_waitlist',
    'me_is_admin',
    'me_allowed_id'
  )
order by p.proname, arguments;

-- 8) Triggers sur les tables concernées.
select
  c.relname as table_name,
  t.tgname as trigger_name,
  pg_get_triggerdef(t.oid) as definition
from pg_trigger t
join pg_class c on c.oid = t.tgrelid
join pg_namespace n on n.oid = c.relnamespace
where not t.tgisinternal
  and n.nspname = 'public'
  and c.relname in ('bookings','extra_sessions')
order by c.relname, t.tgname;
