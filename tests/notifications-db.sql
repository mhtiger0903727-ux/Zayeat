begin;
insert into auth.users(id,email,email_confirmed_at,aud,role) values
 ('8c3f6b11-628a-413b-8adc-0a7000000001','notify-test-a@example.invalid',now(),'authenticated','authenticated'),
 ('8c3f6b11-628a-413b-8adc-0a7000000002','notify-test-b@example.invalid',now(),'authenticated','authenticated');
insert into public.customers(id,file_no,first_name,last_name,phone,address,account_user_id,email) values
 ('8c3f6b11-628a-413b-8adc-0a7100000001',900004991,'Test','A','test-900004991','TEST','8c3f6b11-628a-413b-8adc-0a7000000001','notify-test-a@example.invalid'),
 ('8c3f6b11-628a-413b-8adc-0a7100000002',900004992,'Test','B','test-900004992','TEST','8c3f6b11-628a-413b-8adc-0a7000000002','notify-test-b@example.invalid');
do $$ begin
 if has_function_privilege('anon','public.notification_center(text,integer)','EXECUTE') or has_table_privilege('authenticated','zayeat_notify.events','SELECT') or has_table_privilege('authenticated','zayeat_notify.read_receipts','INSERT') then raise exception 'notification data exposed';end if;
end $$;
set local role authenticated;
do $$ declare a uuid;b uuid;
begin
 perform set_config('request.jwt.claim.sub','8c3f6b11-628a-413b-8adc-0a7000000001',true);
 a:=public.submit_customer_request_with_schedule('test-900004991','[{"name":"test","count":1}]',null,null,null);
 perform set_config('zayeat.test_request_a',a::text,true);
 perform set_config('request.jwt.claim.sub','8c3f6b11-628a-413b-8adc-0a7000000002',true);
 b:=public.submit_customer_request_with_schedule('test-900004992','[{"name":"test","count":1}]',null,null,null);
 perform set_config('zayeat.test_request_b',b::text,true);
end $$;
reset role;
update public.customer_requests set status='accepted' where id=current_setting('zayeat.test_request_a')::uuid;
update public.customer_requests set status='accepted' where id=current_setting('zayeat.test_request_a')::uuid;
set local role authenticated;
do $$ declare a jsonb;b jsonb;eid uuid;
begin
 perform set_config('request.jwt.claim.sub','8c3f6b11-628a-413b-8adc-0a7000000001',true);
 a:=public.notification_center('customer');
 if (a->>'unread')::int<>2 or jsonb_array_length(a->'items')<>2 or (a->'items'->0->>'request_status')<>'accepted' then raise exception 'incorrect customer events or duplicate status event';end if;
 eid:=(a->'items'->0->>'id')::uuid;
 perform set_config('zayeat.test_event_a',eid::text,true);
 a:=public.notification_mark_read('customer',eid);
 if (a->>'unread')::int<>1 then raise exception 'single mark failed';end if;
 a:=public.notification_mark_read('customer',eid);
 if (a->>'unread')::int<>1 then raise exception 'duplicate read changed count';end if;
 perform set_config('request.jwt.claim.sub','8c3f6b11-628a-413b-8adc-0a7000000002',true);
 b:=public.notification_center('customer');
 if (b->>'unread')::int<>1 or jsonb_array_length(b->'items')<>1 or (b->'items'->0->>'request_id')<>current_setting('zayeat.test_request_b') then raise exception 'cross customer leak';end if;
 begin perform public.notification_mark_read('customer',eid);raise exception 'foreign event marked';exception when insufficient_privilege then null;end;
 begin perform public.notification_center('admin');raise exception 'customer accessed admin notifications';exception when insufficient_privilege then null;end;
 b:=public.notification_mark_read('customer',null);
 if (b->>'unread')::int<>0 then raise exception 'mark all failed';end if;
 perform set_config('request.jwt.claim.sub','8c3f6b11-628a-413b-8adc-0a7000000001',true);
 if (public.notification_center('customer')->>'unread')::int<>1 then raise exception 'read receipt affected other account';end if;
end $$;
reset role;
select set_config('request.jwt.claim.sub',(select user_id::text from public.admin_users where role='owner' limit 1),true);
set local role authenticated;
do $$ declare a jsonb;eid uuid;
begin
 a:=public.notification_center('admin',100);
 select (e->>'id')::uuid into eid from jsonb_array_elements(a->'items') e where e->>'request_id'=current_setting('zayeat.test_request_a') and e->>'request_status'='accepted' limit 1;
 if eid is null then raise exception 'admin notification missing';end if;
 a:=public.notification_mark_read('admin',eid);
 if not exists(select 1 from jsonb_array_elements(a->'items') e where e->>'id'=eid::text and (e->>'is_read')::boolean) then raise exception 'admin mark failed';end if;
 begin perform public.notification_center('customer');raise exception 'admin customer mode access incorrectly allowed';exception when insufficient_privilege then null;end;
end $$;
reset role;
rollback;
select 'PASS: notification triggers, no duplicate status events, customer isolation, admin authorization, independent read states, single/all marking; rolled back' as result;