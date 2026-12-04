create index if not exists business_invoices_customer_id_idx on public.business_invoices(customer_id);
create index if not exists finance_ledger_created_by_idx on public.finance_ledger(created_by);
create index if not exists fleet_records_driver_id_idx on public.fleet_records(driver_id);
create index if not exists auction_lots_winner_bid_idx on zayeat_auction.lots(winner_bid);
create index if not exists campaign_interests_customer_id_idx on zayeat_campaign.interests(customer_id);
create schema zayeat_health;
revoke all on schema zayeat_health from public,anon,authenticated;
grant usage on schema zayeat_health to authenticated;
create function zayeat_health.snapshot() returns jsonb language plpgsql stable security definer set search_path='' as $$
declare modules jsonb; protection jsonb; email_queue jsonb; quality jsonb; 
begin
 if auth.uid() is null or not exists(select 1 from public.admin_users where user_id=auth.uid() and role='owner') then raise exception 'permission denied' using errcode='42501';end if;
 select jsonb_agg(jsonb_build_object('key',v.k,'present',to_regprocedure(v.signature) is not null) order by v.seq) into modules from (values
 (1,'referral','public.customer_referral(uuid)'),(2,'booking','public.collection_booking_availability(date)'),(3,'notification','public.notification_center(text,integer)'),(4,'driver_rating','public.driver_rating_tasks()'),(5,'price_history','public.waste_price_history_catalog()'),(6,'wholesale','public.wholesale_lots()'),(7,'auction','public.auction_catalog()'),(8,'heatmap','public.request_heatmap()'),(9,'campaign','public.active_campaigns()'),(10,'smart_report','public.admin_smart_report(integer)'),(12,'health','public.admin_site_health()'))v(seq,k,signature);
 select jsonb_build_object('private_tables',count(*),'rls_enabled',count(*) filter(where c.relrowsecurity),'direct_anon_access',count(*) filter(where has_table_privilege('anon',c.oid,'select,insert,update,delete')),'direct_authenticated_access',count(*) filter(where has_table_privilege('authenticated',c.oid,'select,insert,update,delete'))) into protection from pg_class c join pg_namespace n on n.oid=c.relnamespace where c.relkind in ('r','p') and n.nspname in ('zayeat_referral','zayeat_booking','zayeat_notify','zayeat_driver_rating','zayeat_price_history','zayeat_wholesale','zayeat_auction','zayeat_campaign');
 select jsonb_build_object('pending',count(*) filter(where sent_at is null),'failed',count(*) filter(where sent_at is null and error is not null),'older_than_day',count(*) filter(where sent_at is null and created_at<now()-interval '24 hours')) into email_queue from private.customer_welcome_email_outbox;
 select jsonb_build_object('customers_without_account',(select count(*) from public.customers where account_user_id is null),'customers_without_location',(select count(*) from public.customers where location_latitude is null or location_longitude is null),'open_requests_without_driver',(select count(*) from public.customer_requests where status not in ('completed','rejected') and assigned_driver_id is null)) into quality;
 return jsonb_build_object('checked_at',now(),'modules',modules,'protection',protection,'email_queue',email_queue,'quality',quality);
end $$;
revoke all on function zayeat_health.snapshot() from public,anon,authenticated;
grant execute on function zayeat_health.snapshot() to authenticated;
create function public.admin_site_health() returns jsonb language sql stable security invoker set search_path='' as $$select zayeat_health.snapshot()$$;
revoke all on function public.admin_site_health() from public,anon,authenticated;
grant execute on function public.admin_site_health() to authenticated;