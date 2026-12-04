-- Additive customer referral feature; no monetary reward is issued.
create schema zayeat_referral;
revoke all on schema zayeat_referral from public, anon, authenticated;
grant usage on schema zayeat_referral to authenticated;
create table zayeat_referral.codes (
 customer_id uuid primary key references public.customers(id) on delete cascade,
 code uuid not null unique default gen_random_uuid()
);
create table zayeat_referral.invites (
 referred_id uuid primary key references public.customers(id) on delete cascade,
 referrer_id uuid not null references public.customers(id) on delete cascade,
 created_at timestamptz not null default now(),
 check (referred_id <> referrer_id)
);
create index invites_referrer_idx on zayeat_referral.invites(referrer_id);
alter table zayeat_referral.codes enable row level security;
alter table zayeat_referral.invites enable row level security;
revoke all on all tables in schema zayeat_referral from public, anon, authenticated;
create function zayeat_referral.manage(p_code uuid default null)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare me uuid; inviter uuid; my_code uuid; claimed boolean; total bigint; completed bigint;
begin
 if auth.uid() is null then raise exception 'Login required' using errcode='42501'; end if;
 select c.id into me from public.customers c join auth.users u on u.id=c.account_user_id
 where c.account_user_id=auth.uid() and u.email_confirmed_at is not null for update of c;
 if me is null then raise exception 'Verified customer account required' using errcode='42501'; end if;
 if p_code is not null then
  if exists(select 1 from zayeat_referral.invites where referred_id=me) then
   raise exception 'Referral already registered';
  end if;
  if exists(select 1 from public.customer_requests where customer_id=me) then
   raise exception 'Referral must precede first collection request';
  end if;
  select customer_id into inviter from zayeat_referral.codes where code=p_code;
  if inviter is null or inviter=me or not exists(select 1 from public.customers c join auth.users u on u.id=c.account_user_id where c.id=inviter and u.email_confirmed_at is not null) then
   raise exception 'Invalid referral code';
  end if;
  insert into zayeat_referral.invites(referred_id,referrer_id) values(me,inviter);
 end if;
 insert into zayeat_referral.codes(customer_id) values(me) on conflict(customer_id) do nothing;
 select code into my_code from zayeat_referral.codes where customer_id=me;
 select exists(select 1 from zayeat_referral.invites where referred_id=me) into claimed;
 select count(*), count(*) filter(where exists(select 1 from public.customer_requests r where r.customer_id=i.referred_id and r.status='completed')) into total,completed
 from zayeat_referral.invites i where i.referrer_id=me;
 return jsonb_build_object('code',my_code,'claimed',claimed,'invited',total,'completed',completed,'eligible',not claimed and not exists(select 1 from public.customer_requests where customer_id=me));
end $$;
revoke all on function zayeat_referral.manage(uuid) from public, anon, authenticated;
grant execute on function zayeat_referral.manage(uuid) to authenticated;
create function public.customer_referral(p_code uuid default null)
returns jsonb language sql security invoker set search_path = '' as $$
 select zayeat_referral.manage(p_code);
$$;
revoke all on function public.customer_referral(uuid) from public, anon, authenticated;
grant execute on function public.customer_referral(uuid) to authenticated;
