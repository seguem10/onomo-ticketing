-- Planned maintenance has one on/off switch: the "onomo-maintenance-plans"
-- daily job. While it is paused (before the launch), signing in and the
-- "Créer les tickets échus" button create no ticket either.
begin;

-- Is automatic ticket creation on? Readable by the IT team for the page.
create or replace function public.maintenance_autorun_active()
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select coalesce((select j.active from cron.job j where j.jobname = 'onomo-maintenance-plans' limit 1), false);
$$;
revoke all on function public.maintenance_autorun_active() from public, anon;
grant execute on function public.maintenance_autorun_active() to authenticated;

-- Run on sign-in: nothing while the daily job is paused (otherwise unchanged).
create or replace function public.run_due_maintenance_plans()
returns table (plan_id uuid, ticket_id uuid, numero text)
language plpgsql
security definer
set search_path = ''
as $$
declare
  plan public.maintenance_plans%rowtype;
  actor uuid := auth.uid();
  profile record;
  created record;
  next_date date;
  assignee uuid;
begin
  if actor is null or not public.has_permission('ticket:update:all') then
    return;
  end if;
  if not public.maintenance_autorun_active() then
    return;
  end if;
  select u.email, nullif(trim(concat_ws(' ', u.prenom, u.nom)), '') as name
    into profile from public.utilisateurs u where u.auth_user_id = actor;

  for plan in
    select * from public.maintenance_plans p
    where p.active and p.next_due <= current_date and public.user_has_hotel_scope(p.hotel)
    order by p.next_due
    for update skip locked
  loop
    begin
      assignee := private.maintenance_assignee(plan.hotel);
      -- The assignment checks need an actor who manages the hotel.
      if assignee is not null and not private.assignment_actor_can_manage_hotel(actor, plan.hotel) then
        assignee := null;
      end if;
      insert into public.tickets (titre, description, hotel, categorie, priorite, statut, created_by, created_by_email, created_by_name, assigned_to)
      values (
        plan.title,
        concat('[Maintenance planifiée — échéance du ', to_char(plan.next_due, 'DD/MM/YYYY'), ']', case when plan.description is not null then E'\n\n' || plan.description else '' end),
        plan.hotel, plan.category, plan.priority, 'nouveau', actor, profile.email, coalesce(profile.name, 'Maintenance planifiée'), assignee)
      returning id, tickets.numero into created;

      next_date := plan.next_due;
      loop
        next_date := public.maintenance_next_due(next_date, plan.frequency);
        exit when next_date > current_date;
      end loop;
      update public.maintenance_plans
        set next_due = next_date, last_run_at = now(), last_ticket_id = created.id
        where id = plan.id;

      plan_id := plan.id; ticket_id := created.id; numero := created.numero;
      return next;
    exception when others then
      raise warning 'Maintenance plan % skipped: %', plan.id, sqlerrm;
    end;
  end loop;
end;
$$;
revoke all on function public.run_due_maintenance_plans() from public, anon;
grant execute on function public.run_due_maintenance_plans() to authenticated;

commit;
