create schema zayeat_reporting;
revoke all on schema zayeat_reporting from public,anon,authenticated;
grant usage on schema zayeat_reporting to authenticated;
create function zayeat_reporting.summary(p_days integer default 30) returns jsonb language plpgsql stable security definer set search_path='' as $$
declare today date:=(now() at time zone 'Asia/Tehran')::date; start_at timestamptz; prev_at timestamptz; end_at timestamptz; a jsonb;b jsonb;series jsonb;
begin
 if auth.uid() is null or not coalesce(private.has_admin_permission('requests'),false) then raise exception 'permission denied' using errcode='42501';end if;
 if p_days is null or p_days not in (7,30,90) then raise exception 'invalid report period';end if;
 start_at:=((today-p_days+1)::timestamp at time zone 'Asia/Tehran');prev_at:=((today-2*p_days+1)::timestamp at time zone 'Asia/Tehran');end_at:=((today+1)::timestamp at time zone 'Asia/Tehran');
 select jsonb_build_object('total',count(*),'completed',count(*) filter(where status='completed'),'rejected',count(*) filter(where status='rejected'),'open',count(*) filter(where status not in ('completed','rejected')),'kg',coalesce(sum(actual_weight_kg) filter(where status='completed'),0),'rated',count(customer_rating) filter(where status='completed'),'avg_rating',avg(customer_rating) filter(where status='completed'),'customers',count(distinct customer_id),'unassigned',count(*) filter(where assigned_driver_id is null and status not in ('completed','rejected'))) into a from public.customer_requests where created_at>=start_at and created_at<end_at;
 select jsonb_build_object('total',count(*),'completed',count(*) filter(where status='completed'),'kg',coalesce(sum(actual_weight_kg) filter(where status='completed'),0)) into b from public.customer_requests where created_at>=prev_at and created_at<start_at;
 select coalesce(jsonb_agg(to_jsonb(d) order by d.report_date),'[]'::jsonb) into series from (select (today-p_days+1+i)::text as report_date,count(r.id) as total,count(r.id) filter(where r.status='completed') as completed from generate_series(0,p_days-1) i left join public.customer_requests r on r.created_at>=((today-p_days+1+i)::timestamp at time zone 'Asia/Tehran') and r.created_at<((today-p_days+2+i)::timestamp at time zone 'Asia/Tehran') group by i)d;
 return jsonb_build_object('from',today-p_days+1,'to',today,'current',a,'previous',b,'daily',series);
end $$;
revoke all on function zayeat_reporting.summary(integer) from public,anon,authenticated;
grant execute on function zayeat_reporting.summary(integer) to authenticated;
create function public.admin_smart_report(p_days integer default 30) returns jsonb language sql stable security invoker set search_path='' as $$select zayeat_reporting.summary(p_days)$$;
revoke all on function public.admin_smart_report(integer) from public,anon,authenticated;
grant execute on function public.admin_smart_report(integer) to authenticated;