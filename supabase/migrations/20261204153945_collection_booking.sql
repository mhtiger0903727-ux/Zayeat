-- Collection booking: preserve optional unscheduled requests and existing statuses.
create schema zayeat_booking;
revoke all on schema zayeat_booking from public, anon, authenticated;
grant usage on schema zayeat_booking to authenticated;
create table zayeat_booking.capacity (
 booking_date date not null,
 slot text not null check(slot in ('صبح','ظهر')),
 capacity integer not null check(capacity between 0 and 100),
 primary key(booking_date,slot)
);
alter table zayeat_booking.capacity enable row level security;
revoke all on zayeat_booking.capacity from public, anon, authenticated;
create index customer_requests_booking_idx on public.customer_requests(preferred_date,preferred_slot) where status<>'rejected' and preferred_date is not null;
create function zayeat_booking.valid_day(p_date date) returns boolean language sql stable set search_path='' as $$
 select p_date between (now() at time zone 'Asia/Tehran')::date and (now() at time zone 'Asia/Tehran')::date+30 and extract(dow from p_date) not in (4,5);
$$;
create function zayeat_booking.open_slot(p_date date,p_slot text) returns boolean language sql stable set search_path='' as $$
 select zayeat_booking.valid_day(p_date) and p_slot in ('صبح','ظهر') and (p_date + case p_slot when 'صبح' then time '08:00' else time '11:00' end)>(now() at time zone 'Asia/Tehran');
$$;
create function zayeat_booking.lock_slot(p_date date,p_slot text) returns void language sql set search_path='' as $$
 select pg_advisory_xact_lock(hashtextextended('zayeat-booking:'||(p_date-date '2000-01-01')::text||':'||p_slot,28042));
$$;
create function zayeat_booking.guard_booking() returns trigger language plpgsql security definer set search_path='' as $$
declare cap integer;used integer;
begin
 if tg_op='UPDATE' then
  if new.preferred_date is not distinct from old.preferred_date and new.preferred_slot is not distinct from old.preferred_slot and not(old.status='rejected' and new.status<>'rejected') then return new; end if;
 end if;
 if new.preferred_date is null and new.preferred_slot is null then return new;end if;
 if new.status='rejected' then return new;end if;
 if new.preferred_date is null or new.preferred_slot is null or not coalesce(zayeat_booking.open_slot(new.preferred_date,new.preferred_slot),false) then raise exception 'نوبت در ساعت کاری و ۳۰ روز آینده انتخاب شود';end if;
 perform zayeat_booking.lock_slot(new.preferred_date,new.preferred_slot);
 select coalesce((select c.capacity from zayeat_booking.capacity c where c.booking_date=new.preferred_date and c.slot=new.preferred_slot),1) into cap;
 select count(*) into used from public.customer_requests r where r.preferred_date=new.preferred_date and r.preferred_slot=new.preferred_slot and r.status<>'rejected' and r.id is distinct from new.id;
 if used>=cap then raise exception 'ظرفیت این نوبت تکمیل است؛ نوبت دیگری انتخاب کنید';end if;
 return new;
end $$;
create trigger guard_collection_booking before insert or update of preferred_date,preferred_slot,status on public.customer_requests for each row execute function zayeat_booking.guard_booking();
create function zayeat_booking.availability(p_date date) returns jsonb language plpgsql stable security definer set search_path='' as $$
declare result jsonb;
begin
 if auth.uid() is null then raise exception 'ابتدا وارد حساب شوید' using errcode='42501';end if;
 select jsonb_agg(jsonb_build_object('slot',s.slot,'capacity',coalesce(c.capacity,1),'used',u.used,'remaining',case when zayeat_booking.open_slot(p_date,s.slot) then greatest(0,coalesce(c.capacity,1)-u.used) else 0 end,'open',coalesce(zayeat_booking.open_slot(p_date,s.slot),false)) order by s.ord) into result
 from (values('صبح',1),('ظهر',2)) s(slot,ord)
 left join zayeat_booking.capacity c on c.booking_date=p_date and c.slot=s.slot
 cross join lateral (select count(*)::integer used from public.customer_requests r where r.preferred_date=p_date and r.preferred_slot=s.slot and r.status<>'rejected') u;
 return result;
end $$;
create function zayeat_booking.set_capacity(p_date date,p_slot text,p_capacity integer) returns jsonb language plpgsql security definer set search_path='' as $$
declare used integer;
begin
 if not private.has_admin_permission('planner') then raise exception 'دسترسی مدیریت نوبت ندارید' using errcode='42501';end if;
 if not coalesce(zayeat_booking.valid_day(p_date),false) or p_slot is null or p_slot not in ('صبح','ظهر') or p_capacity is null or p_capacity not between 0 and 100 then raise exception 'تاریخ، بازه یا ظرفیت نامعتبر است';end if;
 perform zayeat_booking.lock_slot(p_date,p_slot);
 select count(*) into used from public.customer_requests where preferred_date=p_date and preferred_slot=p_slot and status<>'rejected';
 if p_capacity<used then raise exception 'ظرفیت نمی‌تواند کمتر از نوبت‌های ثبت‌شده باشد';end if;
 insert into zayeat_booking.capacity(booking_date,slot,capacity) values(p_date,p_slot,p_capacity) on conflict(booking_date,slot) do update set capacity=excluded.capacity;
 return zayeat_booking.availability(p_date);
end $$;
revoke all on all functions in schema zayeat_booking from public, anon, authenticated;
grant execute on function zayeat_booking.availability(date),zayeat_booking.set_capacity(date,text,integer) to authenticated;
create function public.collection_booking_availability(p_date date) returns jsonb language sql stable security invoker set search_path='' as $$select zayeat_booking.availability(p_date)$$;
create function public.admin_collection_booking_capacity(p_date date,p_slot text,p_capacity integer) returns jsonb language sql security invoker set search_path='' as $$select zayeat_booking.set_capacity(p_date,p_slot,p_capacity)$$;
revoke all on function public.collection_booking_availability(date),public.admin_collection_booking_capacity(date,text,integer) from public, anon, authenticated;
grant execute on function public.collection_booking_availability(date),public.admin_collection_booking_capacity(date,text,integer) to authenticated;
-- Keep the existing RPC and ownership check; use Tehran calendar and the trigger above.
create or replace function public.set_request_preference(p_request_id uuid,p_phone text,p_date date,p_slot text) returns boolean language plpgsql security definer set search_path='' as $$
begin
 if p_date is null or p_date<(now() at time zone 'Asia/Tehran')::date or p_date>(now() at time zone 'Asia/Tehran')::date+30 then raise exception 'تاریخ باید در ۳۰ روز آینده باشد';end if;
 if p_slot is null or p_slot not in ('صبح','ظهر') then raise exception 'بازه زمانی معتبر نیست';end if;
 update public.customer_requests r set preferred_date=p_date,preferred_slot=p_slot where r.id=p_request_id and r.status not in ('completed','rejected') and exists(select 1 from public.customers c where c.id=r.customer_id and c.phone=trim(p_phone) and c.account_user_id=auth.uid());
 return found;
end $$;
