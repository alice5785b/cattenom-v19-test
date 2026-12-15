-- V19 uniquement — séances habituelles annulées
-- À exécuter dans le SQL Editor du projet Supabase V19 (uqyvfkjgitufaxmswjzv).
-- Ne pas exécuter sur V18. Ne pas déployer tant que les contrôles ne sont pas validés.

begin;

-- Conserver la date réellement programmée au moment de l'annulation
-- (elle peut être différente de original_date si la séance avait été déplacée).
alter table public.session_exceptions
  add column if not exists cancelled_session_date date;

-- Bloquer toute nouvelle inscription sur une séance habituelle annulée.
-- Ce trigger couvre les insertions participant et administrateur sans réécrire
-- les fonctions book_session/admin_book_user existantes.
create or replace function public.v19_reject_cancelled_regular_booking()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  if exists (
    select 1
    from public.session_exceptions e
    where e.is_cancelled = true
      and coalesce(e.cancelled_session_date, e.original_date) = new.session_date
  ) then
    raise exception 'Cette séance habituelle est annulée. Aucune réservation n’est possible.';
  end if;
  return new;
end;
$$;

drop trigger if exists v19_reject_cancelled_regular_booking_insert on public.bookings;
drop trigger if exists v19_reject_cancelled_regular_booking_update on public.bookings;

-- PostgreSQL n'autorise pas une liste de colonnes UPDATE OF combinée
-- à l'événement INSERT dans un même trigger.
create trigger v19_reject_cancelled_regular_booking_insert
before insert on public.bookings
for each row execute function public.v19_reject_cancelled_regular_booking();

create trigger v19_reject_cancelled_regular_booking_update
before update of session_date on public.bookings
for each row execute function public.v19_reject_cancelled_regular_booking();

-- Annuler une séance habituelle : archiver toutes les inscriptions et la liste
-- d'attente, sans promotion, puis supprimer les lignes actives.
create or replace function public.admin_cancel_regular_session(p_original_date date)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  v_session_date date;
  v_is_cancelled boolean;
  v_today date := (now() at time zone 'Europe/Paris')::date;
begin
  if not public.me_is_admin() then
    raise exception 'Administrateur requis';
  end if;

  if p_original_date is null
     or extract(isodow from p_original_date) not in (1, 4) then
    raise exception 'La séance doit être un lundi ou un jeudi';
  end if;

  if p_original_date < v_today then
    raise exception 'Impossible de modifier une séance passée';
  end if;

  -- Verrouiller la date d'origine avant de lire l'exception.
  perform pg_advisory_xact_lock(hashtext(p_original_date::text));

  select e.is_cancelled, coalesce(e.new_date, e.cancelled_session_date, e.original_date)
    into v_is_cancelled, v_session_date
  from public.session_exceptions e
  where e.original_date = p_original_date
  for update;

  if coalesce(v_is_cancelled, false) then
    raise exception 'Cette séance est déjà annulée';
  end if;

  v_session_date := coalesce(v_session_date, p_original_date);

  -- Verrouiller aussi la date effective. Les réservations concurrentes sont
  -- ainsi sérialisées avec cette annulation. Si les deux dates diffèrent,
  -- l'ordre lexical évite de prendre les deux verrous dans un ordre variable.
  if v_session_date <> p_original_date then
    perform pg_advisory_xact_lock(hashtext(least(v_session_date, p_original_date)::text));
    perform pg_advisory_xact_lock(hashtext(greatest(v_session_date, p_original_date)::text));
  end if;

  -- Archive des personnes inscrites et en attente. Aucun changement de statut
  -- dans bookings : le trigger de promotion de file d'attente ne se déclenche pas.
  insert into public.booking_cancellations
    (session_date, user_id, full_name, email, previous_status, cancelled_by, cancelled_at)
  select
    b.session_date, b.user_id, u.full_name, u.email, b.status, 'admin', now()
  from public.bookings b
  join public.allowed_users u on u.id = b.user_id
  where b.session_date = v_session_date;

  delete from public.bookings
  where session_date = v_session_date;

  insert into public.session_exceptions
    (original_date, new_date, is_cancelled, cancelled_session_date, updated_at)
  values
    (p_original_date, null, true, v_session_date, now())
  on conflict (original_date)
  do update set
    new_date = null,
    is_cancelled = true,
    cancelled_session_date = excluded.cancelled_session_date,
    updated_at = now();
end;
$$;

-- Identité d'une séance : sait retrouver une séance annulée via sa date effective.
create or replace function public.admin_session_identity(p_session_date date)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_extra public.extra_sessions%rowtype;
  v_origin date;
  v_cancelled boolean := false;
begin
  if not public.me_is_admin() then
    raise exception 'Administrateur requis';
  end if;

  select * into v_extra
  from public.extra_sessions
  where session_date = p_session_date and is_cancelled = false;

  if found then
    return jsonb_build_object(
      'session_type', 'extra',
      'session_id', v_extra.id,
      'original_date', coalesce(v_extra.original_date, v_extra.session_date)
    );
  end if;

  select e.original_date, e.is_cancelled
    into v_origin, v_cancelled
  from public.session_exceptions e
  where (e.is_cancelled = false and e.new_date = p_session_date)
     or (e.is_cancelled = true
         and coalesce(e.cancelled_session_date, e.original_date) = p_session_date)
  order by e.updated_at desc
  limit 1;

  if v_origin is null then
    select original_date into v_origin
    from public.session_exceptions
    where original_date = p_session_date
    limit 1;
  end if;

  return jsonb_build_object(
    'session_type', 'regular',
    'original_date', coalesce(v_origin, p_session_date),
    'is_cancelled', coalesce(v_cancelled, false)
  );
end;
$$;

-- RPC participant : séances habituelles annulées à venir.
create or replace function public.v19_test_cancelled_regular_sessions()
returns table(session_date date, original_date date)
language sql
security definer
set search_path = public
as $$
  select
    coalesce(e.cancelled_session_date, e.original_date) as session_date,
    e.original_date
  from public.session_exceptions e
  where e.is_cancelled = true
    and coalesce(e.cancelled_session_date, e.original_date) >=
        (now() at time zone 'Europe/Paris')::date
  order by coalesce(e.cancelled_session_date, e.original_date);
$$;

-- RPC administration : séances annulées à venir, avec date d'origine pour rétablir.
create or replace function public.admin_list_cancelled_regular_sessions()
returns table(session_date date, original_date date)
language plpgsql
security definer
set search_path = public
as $$
begin
  if not public.me_is_admin() then
    raise exception 'Administrateur requis';
  end if;

  return query
  select
    coalesce(e.cancelled_session_date, e.original_date) as session_date,
    e.original_date
  from public.session_exceptions e
  where e.is_cancelled = true
    and coalesce(e.cancelled_session_date, e.original_date) >=
        (now() at time zone 'Europe/Paris')::date
  order by coalesce(e.cancelled_session_date, e.original_date);
end;
$$;

-- Accès RPC : les fonctions de lecture restent appelables par les utilisateurs
-- authentifiés ; la RPC d'administration vérifie elle-même le rôle.
grant execute on function public.v19_test_cancelled_regular_sessions() to authenticated;
grant execute on function public.admin_list_cancelled_regular_sessions() to authenticated;
grant execute on function public.admin_session_identity(date) to authenticated;
grant execute on function public.admin_cancel_regular_session(date) to authenticated;

commit;
