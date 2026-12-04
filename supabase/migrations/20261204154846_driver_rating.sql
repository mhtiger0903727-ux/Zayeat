create schema zayeat_driver_rating;
revoke all on schema zayeat_driver_rating from public,anon,authenticated;
grant usage on schema zayeat_driver_rating to authenticated;
create table zayeat_driver_rating.ratings(
 request_id uuid primary key references public.customer_requests(id) on delete cascade,
 driver_id uuid not null references public.drivers(id) on delete cascade,
 score smallint not null check(score between 1 and 5),
 created_at timestamptz not null default now()
);
create index driver_ratings_driver_idx on zayeat_driver_rating.ratings(driver_id);
alter table zayeat_driver_rating.ratings enable row level security;
revoke all on zayeat_driver_rating.ratings from public,anon,authenticated;
create function zayeat_driver_rating.tasks() returns jsonb language plpgsql stable security definer set search_path='' as $$
declare cid uuid;result jsonb;
begin
 select id into cid from public.customers where account_user_id=auth.uid();
 if cid is null then raise exception 'Customer account required' using errcode='42501';end if;
 select coalesce(jsonb_agg(to_jsonb(x) order by x.updated_at desc),'[]'::jsonb) into result from(
 select r.id as request_id,r.updated_at,d.first_name||' '||d.last_name as driver_name,t.score
 from public.customer_requests r join public.drivers d on d.id=r.assigned_driver_id left join zayeat_driver_rating.ratings t on t.request_id=r.id
 where r.customer_id=cid and r.status='completed' order by r.updated_at desc limit 100
 )x;
 return result;
end $$;
create function zayeat_driver_rating.submit(p_request_id uuid,p_score integer) returns jsonb language plpgsql security definer set search_path='' as $$
declare did uuid;
begin
 if auth.uid() is null then raise exception 'Customer account required' using errcode='42501';end if;
 if p_score is null or p_score not between 1 and 5 then raise exception 'Score must be between 1 and 5';end if;
 select r.assigned_driver_id into did from public.customer_requests r join public.customers c on c.id=r.customer_id where r.id=p_request_id and c.account_user_id=auth.uid() and r.status='completed' for update of r;
 if did is null then raise exception 'Completed assigned request required' using errcode='42501';end if;
 insert into zayeat_driver_rating.ratings(request_id,driver_id,score) values(p_request_id,did,p_score) on conflict(request_id) do nothing;
 if not found then raise exception 'Driver already rated';end if;
 return zayeat_driver_rating.tasks();
end $$;
create function zayeat_driver_rating.ranking() returns jsonb language plpgsql stable security definer set search_path='' as $$
declare result jsonb;
begin
 if not (private.has_admin_permission('drivers') or private.has_admin_permission('requests')) then raise exception 'Ranking access denied' using errcode='42501';end if;
 with stats as(
 select d.id,d.personnel_code,d.first_name||' '||d.last_name as driver_name,
 (select count(*) from public.customer_requests r where r.assigned_driver_id=d.id and r.status='completed') as completed,
 (select count(*) from zayeat_driver_rating.ratings t where t.driver_id=d.id) as rating_count,
 (select avg(t.score) from zayeat_driver_rating.ratings t where t.driver_id=d.id) as average
 from public.drivers d
 ), ranks as(select *,case when rating_count>0 then dense_rank() over(order by average desc nulls last,rating_count desc) else null end as rank from stats)
 select coalesce(jsonb_agg(to_jsonb(r) order by rank nulls last,personnel_code),'[]'::jsonb) into result from ranks r;
 return result;
end $$;
create function zayeat_driver_rating.mine() returns jsonb language plpgsql stable security definer set search_path='' as $$
declare did uuid;result jsonb;
begin
 select id into did from public.drivers where auth_user_id=auth.uid();
 if did is null then raise exception 'Driver account required' using errcode='42501';end if;
 select jsonb_build_object('completed',(select count(*) from public.customer_requests where assigned_driver_id=did and status='completed'),'rating_count',count(*),'average',avg(score)) into result from zayeat_driver_rating.ratings where driver_id=did;
 return result;
end $$;
revoke all on all functions in schema zayeat_driver_rating from public,anon,authenticated;
grant execute on function zayeat_driver_rating.tasks(),zayeat_driver_rating.submit(uuid,integer),zayeat_driver_rating.ranking(),zayeat_driver_rating.mine() to authenticated;
create function public.driver_rating_tasks() returns jsonb language sql stable security invoker set search_path='' as $$select zayeat_driver_rating.tasks()$$;
create function public.driver_rating_submit(p_request_id uuid,p_score integer) returns jsonb language sql security invoker set search_path='' as $$select zayeat_driver_rating.submit(p_request_id,p_score)$$;
create function public.admin_driver_ranking() returns jsonb language sql stable security invoker set search_path='' as $$select zayeat_driver_rating.ranking()$$;
create function public.my_driver_rating() returns jsonb language sql stable security invoker set search_path='' as $$select zayeat_driver_rating.mine()$$;
revoke all on function public.driver_rating_tasks(),public.driver_rating_submit(uuid,integer),public.admin_driver_ranking(),public.my_driver_rating() from public,anon,authenticated;
grant execute on function public.driver_rating_tasks(),public.driver_rating_submit(uuid,integer),public.admin_driver_ranking(),public.my_driver_rating() to authenticated;
