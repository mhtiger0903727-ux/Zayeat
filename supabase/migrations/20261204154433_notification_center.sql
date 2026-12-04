-- In-app notifications, independent per account; existing request inbox stays intact.
create schema zayeat_notify;
revoke all on schema zayeat_notify from public, anon, authenticated;
grant usage on schema zayeat_notify to authenticated;
create table zayeat_notify.events (
 id uuid primary key default gen_random_uuid(),
 audience text not null check(audience in ('customer','admin')),
 customer_id uuid not null references public.customers(id) on delete cascade,
 request_id uuid not null references public.customer_requests(id) on delete cascade,
 kind text not null check(kind in ('request_created','request_status')),
 request_status text not null,
 created_at timestamptz not null default clock_timestamp()
);
create index events_customer_idx on zayeat_notify.events(customer_id,created_at desc) where audience='customer';
create index events_admin_idx on zayeat_notify.events(created_at desc) where audience='admin';
create index events_request_idx on zayeat_notify.events(request_id);
create index events_customer_fk_idx on zayeat_notify.events(customer_id);
create table zayeat_notify.read_receipts (
 user_id uuid not null references auth.users(id) on delete cascade,
 event_id uuid not null references zayeat_notify.events(id) on delete cascade,
 read_at timestamptz not null default now(),
 primary key(user_id,event_id)
);
create index read_receipts_event_idx on zayeat_notify.read_receipts(event_id);
alter table zayeat_notify.events enable row level security;
alter table zayeat_notify.read_receipts enable row level security;
revoke all on all tables in schema zayeat_notify from public,anon,authenticated;
create function zayeat_notify.on_request_change() returns trigger language plpgsql security definer set search_path='' as $$
declare event_kind text;
begin
 if tg_op='INSERT' then event_kind:='request_created';
 elsif new.status is distinct from old.status then event_kind:='request_status';
 else return new; end if;
 insert into zayeat_notify.events(audience,customer_id,request_id,kind,request_status)
 values ('customer',new.customer_id,new.id,event_kind,new.status),('admin',new.customer_id,new.id,event_kind,new.status);
 return new;
end $$;
create trigger notify_request_change after insert or update of status on public.customer_requests for each row execute function zayeat_notify.on_request_change();
create function zayeat_notify.authorize(p_audience text) returns uuid language plpgsql stable security definer set search_path='' as $$
declare cid uuid;
begin
 if auth.uid() is null then raise exception 'Login required' using errcode='42501';end if;
 if p_audience='admin' then
  if not private.has_admin_permission('requests') then raise exception 'Notification access denied' using errcode='42501';end if;
  return null;
 elsif p_audience='customer' then
  select id into cid from public.customers where account_user_id=auth.uid();
  if cid is null then raise exception 'Notification access denied' using errcode='42501';end if;
  return cid;
 else raise exception 'Invalid notification audience';
 end if;
end $$;
create function zayeat_notify.list_events(p_audience text,p_limit integer default 50) returns jsonb language plpgsql stable security definer set search_path='' as $$
declare cid uuid; payload jsonb; unread bigint;
begin
 cid:=zayeat_notify.authorize(p_audience);
 select count(*) into unread from zayeat_notify.events e where e.audience=p_audience and (p_audience='admin' or e.customer_id=cid) and not exists(select 1 from zayeat_notify.read_receipts r where r.user_id=auth.uid() and r.event_id=e.id);
 select coalesce(jsonb_agg(to_jsonb(x) order by x.created_at desc,x.id desc),'[]'::jsonb) into payload from (
 select e.id,e.kind,e.request_id,e.request_status,e.created_at,exists(select 1 from zayeat_notify.read_receipts r where r.user_id=auth.uid() and r.event_id=e.id) as is_read
 from zayeat_notify.events e where e.audience=p_audience and (p_audience='admin' or e.customer_id=cid)
 order by e.created_at desc,e.id desc limit least(100,greatest(1,coalesce(p_limit,50)))
 ) x;
 return jsonb_build_object('unread',unread,'items',payload);
end $$;
create function zayeat_notify.mark_read(p_audience text,p_event_id uuid default null) returns jsonb language plpgsql security definer set search_path='' as $$
declare cid uuid;
begin
 cid:=zayeat_notify.authorize(p_audience);
 if p_event_id is not null and not exists(select 1 from zayeat_notify.events e where e.id=p_event_id and e.audience=p_audience and (p_audience='admin' or e.customer_id=cid)) then raise exception 'Notification access denied' using errcode='42501';end if;
 insert into zayeat_notify.read_receipts(user_id,event_id)
 select auth.uid(),e.id from zayeat_notify.events e where e.audience=p_audience and (p_audience='admin' or e.customer_id=cid) and (p_event_id is null or e.id=p_event_id)
 on conflict(user_id,event_id) do nothing;
 return zayeat_notify.list_events(p_audience,50);
end $$;
revoke all on all functions in schema zayeat_notify from public,anon,authenticated;
grant execute on function zayeat_notify.list_events(text,integer),zayeat_notify.mark_read(text,uuid) to authenticated;
create function public.notification_center(p_audience text,p_limit integer default 50) returns jsonb language sql stable security invoker set search_path='' as $$select zayeat_notify.list_events(p_audience,p_limit)$$;
create function public.notification_mark_read(p_audience text,p_event_id uuid default null) returns jsonb language sql security invoker set search_path='' as $$select zayeat_notify.mark_read(p_audience,p_event_id)$$;
revoke all on function public.notification_center(text,integer),public.notification_mark_read(text,uuid) from public,anon,authenticated;
grant execute on function public.notification_center(text,integer),public.notification_mark_read(text,uuid) to authenticated;
