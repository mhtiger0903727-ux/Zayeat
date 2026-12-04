create schema zayeat_heatmap;
revoke all on schema zayeat_heatmap from public,anon,authenticated;
grant usage on schema zayeat_heatmap to authenticated;
create function zayeat_heatmap.cells() returns jsonb language plpgsql stable security definer set search_path='' as $$declare v jsonb;begin if not coalesce(private.has_admin_permission('requests'),false) then raise exception 'permission denied';end if;select coalesce(jsonb_agg(to_jsonb(x) order by x.request_count desc),'[]') into v from (select floor(c.location_latitude*50)/50 lat,floor(c.location_longitude*50)/50 lng,count(*) request_count,count(distinct c.id) customer_count from public.customer_requests r join public.customers c on c.id=r.customer_id where r.created_at>=now()-interval '90 days' and r.status<>'rejected' and c.location_latitude>=-90 and c.location_latitude<90 and c.location_longitude>=-180 and c.location_longitude<180 group by 1,2 having count(distinct c.id)>=3 order by count(*) desc limit 500)x;return v;end$$;
revoke all on function zayeat_heatmap.cells() from public,anon,authenticated;
grant execute on function zayeat_heatmap.cells() to authenticated;
create function public.request_heatmap() returns jsonb language sql stable security invoker set search_path='' as $$select zayeat_heatmap.cells()$$;
revoke all on function public.request_heatmap() from public,anon,authenticated;
grant execute on function public.request_heatmap() to authenticated;