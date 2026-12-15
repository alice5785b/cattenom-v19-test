-- V19 uniquement — séances habituelles annulées
-- Projet Supabase V19 : uqyvfkjgitufaxmswjzv
-- Préparation uniquement : relire ce fichier avant exécution.
-- Ne jamais exécuter sur V18.

begin;

-- Mémorise la date réellement planifiée au moment de l'annulation.
-- Indispensable lorsqu'une séance habituelle avait été déplacée.
alter table public.session_exceptions
  add column if not exists cancelled_session_date date;

-- Protection centralisée : bloque toute nouvelle réservation ou tout
-- changement de date vers une séance habituelle annulée, y compris via RPC admin.
create or replace function public.v19_reject_cancelled_regular_booking()
returns trigger
language plpgsql
security definer
set search_path = public, pg_temp
as $$
begin
  -- Même verrou par date que book_session et admin_book_user.
  -- Une réservation concurrente attendra la fin de l'annulation, puis
  -- constatera que la séance est annulée (ou sera archivée par celle-ci).
  perform pg_advisory_xact_lock(hashtext(new.session_date::text));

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

create trigger v19_reject_cancelled_regular_booking_insert
before insert on public.bookings
for each row execute function public.v19_reject_cancelled_regular_booking();

create trigger v19_reject_cancelled_regular_booking_update
before update of session_date on public.bookings
for each row
when (old.session_date is distinct from new.session_date)
execute function public.v19_reject_cancelled_regular_booking();

-- Annule une séance habituelle.
-- Les deux dates (origine et date effective) sont verrouillées dans un ordre
-- déterministe, puis l'exception est relue sous verrou pour détecter un
-- déplacement concurrent. Les réservations sont archivées puis supprimées,
-- sans promotion de la liste d'attente.
create or replace function public.admin_cancel_regular_session(p_original_date date)
returns void
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_session_date date;
  v_check_session_date date;
  v_is_cancelled boolean;
  v_today date := (now() at time zone 'Europe/Paris')::date;
  v_lock_date date;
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

  -- Même verrou global que admin_move_regular_session et le rétablissement.
  -- Il sérialise toutes les modifications administratives du calendrier.
  perform pg_advisory_xact_lock(194817, 1);

  -- Première lecture sans verrou : déterminer les dates à verrouiller.
  select
    e.is_cancelled,
    coalesce(e.new_date, e.cancelled_session_date, e.original_date)
  into v_is_cancelled, v_session_date
  from public.session_exceptions e
  where e.original_date = p_original_date;

  if coalesce(v_is_cancelled, false) then
    raise exception 'Cette séance est déjà annulée';
  end if;

  v_session_date := coalesce(v_session_date, p_original_date);

  -- Même ordre de prise des verrous pour les deux dates.
  for v_lock_date in
    select distinct d
    from unnest(array[p_original_date, v_session_date]) as dates(d)
    order by d
  loop
    perform pg_advisory_xact_lock(hashtext(v_lock_date::text));
  end loop;

  -- Relire l'exception sous verrou. Si elle a changé depuis la première
  -- lecture, on arrête proprement : l'administrateur pourra recommencer.
  select
    e.is_cancelled,
    coalesce(e.new_date, e.cancelled_session_date, e.original_date)
  into v_is_cancelled, v_check_session_date
  from public.session_exceptions e
  where e.original_date = p_original_date
  for update;

  if coalesce(v_is_cancelled, false) then
    raise exception 'Cette séance est déjà annulée';
  end if;

  v_check_session_date := coalesce(v_check_session_date, p_original_date);

  if v_check_session_date <> v_session_date then
    raise exception 'La séance vient d’être déplacée. Actualisez puis recommencez l’annulation.';
  end if;

  -- Archive toutes les personnes inscrites et en liste d'attente.
  -- L'INSERT et le DELETE ne modifient aucun statut : aucune promotion n'est déclenchée.
  insert into public.booking_cancellations
    (session_date, user_id, full_name, email, previous_status, cancelled_by, cancelled_at)
  select
    b.session_date,
    b.user_id,
    u.full_name,
    u.email,
    b.status,
    'admin',
    now()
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

-- Rétablit une séance annulée sans restaurer les anciennes inscriptions.
-- Le verrou global est partagé avec le déplacement et l'annulation.
create or replace function public.admin_restore_regular_session(p_original_date date)
returns void
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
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
    raise exception 'Impossible de rétablir une séance passée';
  end if;

  perform pg_advisory_xact_lock(194817, 1);
  perform pg_advisory_xact_lock(hashtext(p_original_date::text));

  if not exists (
    select 1
    from public.session_exceptions
    where original_date = p_original_date
      and is_cancelled = true
  ) then
    raise exception 'Aucune séance annulée à cette date';
  end if;

  if exists (
    select 1
    from public.extra_sessions
    where session_date = p_original_date
      and is_cancelled = false
  ) then
    raise exception 'Une séance exceptionnelle existe déjà à cette date';
  end if;

  if exists (
    select 1
    from public.session_exceptions
    where new_date = p_original_date
      and original_date <> p_original_date
      and is_cancelled = false
  ) then
    raise exception 'Une autre séance a déjà été déplacée à cette date';
  end if;

  delete from public.session_exceptions
  where original_date = p_original_date
    and is_cancelled = true;
end;
$$;

-- Identifie une séance habituelle active, déplacée ou annulée.
create or replace function public.admin_session_identity(p_session_date date)
returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_extra public.extra_sessions%rowtype;
  v_origin date;
  v_cancelled boolean := false;
begin
  if not public.me_is_admin() then
    raise exception 'Administrateur requis';
  end if;

  select *
  into v_extra
  from public.extra_sessions
  where session_date = p_session_date
    and is_cancelled = false;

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
    select e.original_date, e.is_cancelled
    into v_origin, v_cancelled
    from public.session_exceptions e
    where e.original_date = p_session_date
    limit 1;
  end if;

  return jsonb_build_object(
    'session_type', 'regular',
    'original_date', coalesce(v_origin, p_session_date),
    'is_cancelled', coalesce(v_cancelled, false)
  );
end;
$$;

-- RPC participant : dates des séances habituelles annulées à venir.
create or replace function public.v19_test_cancelled_regular_sessions()
returns table(session_date date, original_date date)
language plpgsql
security definer
set search_path = public, pg_temp
as $$
begin
  if auth.uid() is null then
    raise exception 'Accès non autorisé';
  end if;

  return query
  select
    coalesce(e.cancelled_session_date, e.original_date),
    e.original_date
  from public.session_exceptions e
  where e.is_cancelled = true
    and coalesce(e.cancelled_session_date, e.original_date) >=
        (now() at time zone 'Europe/Paris')::date
  order by coalesce(e.cancelled_session_date, e.original_date);
end;
$$;

-- RPC administration : mêmes dates, avec date d'origine pour le rétablissement.
create or replace function public.admin_list_cancelled_regular_sessions()
returns table(session_date date, original_date date)
language plpgsql
security definer
set search_path = public, pg_temp
as $$
begin
  if not public.me_is_admin() then
    raise exception 'Administrateur requis';
  end if;

  return query
  select
    coalesce(e.cancelled_session_date, e.original_date),
    e.original_date
  from public.session_exceptions e
  where e.is_cancelled = true
    and coalesce(e.cancelled_session_date, e.original_date) >=
        (now() at time zone 'Europe/Paris')::date
  order by coalesce(e.cancelled_session_date, e.original_date);
end;
$$;

-- Droits RPC : authentification obligatoire ; les fonctions admin vérifient
-- également le rôle administrateur à l'intérieur de leur code.
revoke all on function public.v19_reject_cancelled_regular_booking() from public, anon, authenticated;
revoke all on function public.v19_test_cancelled_regular_sessions() from public, anon;
revoke all on function public.admin_list_cancelled_regular_sessions() from public, anon;
revoke all on function public.admin_session_identity(date) from public, anon;
revoke all on function public.admin_cancel_regular_session(date) from public, anon;
revoke all on function public.admin_restore_regular_session(date) from public, anon;

grant execute on function public.v19_test_cancelled_regular_sessions() to authenticated;
grant execute on function public.admin_list_cancelled_regular_sessions() to authenticated;
grant execute on function public.admin_session_identity(date) to authenticated;
grant execute on function public.admin_cancel_regular_session(date) to authenticated;
grant execute on function public.admin_restore_regular_session(date) to authenticated;

commit;
