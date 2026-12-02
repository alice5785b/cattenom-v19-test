-- V19 uniquement — suppression d'un participant et de tout son historique.
-- Projet cible : uqyvfkjgitufaxmswjzv
-- À exécuter dans le SQL Editor V19 après vérification du projet sélectionné.
-- La RPC retourne l'UUID auth.users à supprimer ensuite par l'Edge Function.

create or replace function public.admin_delete_user_data(p_user_id uuid)
returns uuid
language plpgsql
security definer
set search_path = pg_catalog, public
as $function$
declare
  v_auth_user_id uuid;
  v_email text;
  v_is_admin boolean;
  v_date date;
  v_freed_dates date[];
  v_affected_dates date[];
  v_today date := (timezone('Europe/Paris', now()))::date;
begin
  if not public.me_is_admin() then
    raise exception 'Administrateur requis';
  end if;

  if p_user_id is null then
    raise exception 'Utilisateur invalide';
  end if;

  if p_user_id = public.me_allowed_id() then
    raise exception 'Vous ne pouvez pas supprimer votre propre compte';
  end if;

  select u.email, u.is_admin
    into v_email, v_is_admin
  from public.allowed_users u
  where u.id = p_user_id
  for update;

  if not found then
    raise exception 'Participant introuvable';
  end if;

  if v_is_admin is true then
    raise exception 'Un administrateur ne peut pas être supprimé';
  end if;

  select a.id
    into v_auth_user_id
  from auth.users a
  where lower(a.email) = lower(v_email)
  order by a.created_at
  limit 1;

  if v_auth_user_id is null then
    raise exception 'Compte Auth correspondant introuvable : suppression interrompue';
  end if;

  -- Toutes les séances futures touchées doivent être verrouillées et leur file renumérotée.
  select coalesce(array_agg(distinct b.session_date), '{}'::date[])
    into v_affected_dates
  from public.bookings b
  where b.user_id = p_user_id
    and b.session_date >= v_today;

  -- Seules les séances où une place booked est réellement libérée déclenchent une promotion.
  select coalesce(array_agg(distinct b.session_date), '{}'::date[])
    into v_freed_dates
  from public.bookings b
  where b.user_id = p_user_id
    and b.session_date >= v_today
    and b.status = 'booked';

  -- Verrouiller les séances concernées avant toute suppression.
  foreach v_date in array v_affected_dates loop
    perform pg_advisory_xact_lock(hashtext(v_date::text));
  end loop;

  -- Retirer les éventuelles références au créateur sans supprimer les séances.
  update public.extra_sessions
  set created_by = null
  where created_by = p_user_id;

  -- Supprimer toutes les réservations, passées et futures, et tout l'historique
  -- d'annulation rattaché à cet identifiant.
  delete from public.booking_cancellations
  where user_id = p_user_id;

  delete from public.bookings
  where user_id = p_user_id;

  -- Promouvoir une personne uniquement pour chaque séance où ce participant
  -- occupait une place booked future.
  foreach v_date in array v_freed_dates loop
    -- La promotion n'est requise que si une place est disponible.
    if (select count(*) from public.bookings
        where session_date = v_date and status = 'booked') < 20 then
      update public.bookings b
      set status = 'booked', position = null
      where b.id = (
        select w.id
        from public.bookings w
        where w.session_date = v_date
          and w.status = 'waitlist'
        order by w.position nulls last, w.created_at, w.id
        limit 1
      );
    end if;

  end loop;

  -- Renuméroter aussi les files des séances où la personne était uniquement en attente.
  foreach v_date in array v_affected_dates loop
    perform public.resequence_waitlist(v_date);
  end loop;

  -- Nettoyage facultatif des abonnements push V19 liés à l'UUID Auth.
  if to_regclass('public.v19_push_subscriptions') is not null then
    if exists (
      select 1 from information_schema.columns
      where table_schema='public'
        and table_name='v19_push_subscriptions'
        and column_name='auth_user_id'
    ) then
      execute 'delete from public.v19_push_subscriptions where auth_user_id = $1'
      using v_auth_user_id;
    end if;
  end if;

  delete from public.allowed_users where id = p_user_id;

  return v_auth_user_id;
end;
$function$;

revoke all on function public.admin_delete_user_data(uuid) from public;
grant execute on function public.admin_delete_user_data(uuid) to authenticated;
