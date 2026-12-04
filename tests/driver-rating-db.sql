begin;
insert into auth.users(id,email,email_confirmed_at,aud,role) values
 ('8c3f6b11-628a-413b-8adc-0a7000000001','rating-a@example.invalid',now(),'authenticated','authenticated'),
 ('8c3f6b11-628a-413b-8adc-0a7000000002','rating-b@example.invalid',now(),'authenticated','authenticated'),
 ('8c3f6b11-628a-413b-8adc-0a7000000003','rating-driver@example.invalid',now(),'authenticated','authenticated');
insert into public.customers(id,file_no,first_name,last_name,phone,address,account_user_id,email) values
 ('8c3f6b11-628a-413b-8adc-0a7100000001',900004991,'Test','A','test-900004991','TEST','8c3f6b11-628a-413b-8adc-0a7000000001','rating-a@example.invalid'),
 ('8c3f6b11-628a-413b-8adc-0a7100000002',900004992,'Test','B','test-900004992','TEST','8c3f6b11-628a-413b-8adc-0a7000000002','rating-b@example.invalid');
insert into public.drivers(id,personnel_code,first_name,last_name,phone,national_id,plate,vehicle_type,auth_user_id) values
 ('8c3f6b11-628a-413b-8adc-0a7200000001',900004991,'Test','Driver','09000004991','9990004991','TEST1','نیسان آبی','8c3f6b11-628a-413b-8adc-0a7000000003'),
 ('8c3f6b11-628a-413b-8adc-0a7200000002',900004992,'Test','Unrated','09000004992','9990004992','TEST2','نیسان آبی',null);
insert into public.customer_requests(id,customer_id,items,status,assigned_driver_id,actual_weight_kg) values
 ('8c3f6b11-628a-413b-8adc-0a7300000001','8c3f6b11-628a-413b-8adc-0a7100000001','[{"name":"test A"}]','completed','8c3f6b11-628a-413b-8adc-0a7200000001',1),
 ('8c3f6b11-628a-413b-8adc-0a7300000002','8c3f6b11-628a-413b-8adc-0a7100000002','[{"name":"test B"}]','completed','8c3f6b11-628a-413b-8adc-0a7200000001',1),
 ('8c3f6b11-628a-413b-8adc-0a7300000003','8c3f6b11-628a-413b-8adc-0a7100000002','[{"name":"test C"}]','new','8c3f6b11-628a-413b-8adc-0a7200000002',null);
do $$begin if has_function_privilege('anon','public.driver_rating_tasks()','EXECUTE') or has_table_privilege('authenticated','zayeat_driver_rating.ratings','SELECT') then raise exception 'driver ratings exposed';end if;end$$;
set local role authenticated;
do $$declare a jsonb;
begin
 perform set_config('request.jwt.claim.sub','8c3f6b11-628a-413b-8adc-0a7000000001',true);
 a:=public.driver_rating_tasks();
 if jsonb_array_length(a)<>1 or a->0->>'request_id'<>'8c3f6b11-628a-413b-8adc-0a7300000001' then raise exception 'customer task isolation failed';end if;
 begin perform public.driver_rating_submit('8c3f6b11-628a-413b-8adc-0a7300000002',5);raise exception 'foreign rating accepted';exception when insufficient_privilege then null;end;
 begin perform public.driver_rating_submit('8c3f6b11-628a-413b-8adc-0a7300000001',6);raise exception 'invalid score accepted';exception when others then if sqlerrm<>'Score must be between 1 and 5' then raise;end if;end;
 a:=public.driver_rating_submit('8c3f6b11-628a-413b-8adc-0a7300000001',5);
 if (a->0->>'score')::int<>5 then raise exception 'rating not returned';end if;
 begin perform public.driver_rating_submit('8c3f6b11-628a-413b-8adc-0a7300000001',4);raise exception 'duplicate rating accepted';exception when others then if sqlerrm<>'Driver already rated' then raise;end if;end;
 begin perform public.admin_driver_ranking();raise exception 'customer accessed ranking';exception when insufficient_privilege then null;end;
 perform set_config('request.jwt.claim.sub','8c3f6b11-628a-413b-8adc-0a7000000002',true);
 begin perform public.driver_rating_submit('8c3f6b11-628a-413b-8adc-0a7300000003',5);raise exception 'noncompleted rating accepted';exception when insufficient_privilege then null;end;
 perform public.driver_rating_submit('8c3f6b11-628a-413b-8adc-0a7300000002',3);
 perform set_config('request.jwt.claim.sub','8c3f6b11-628a-413b-8adc-0a7000000003',true);
 a:=public.my_driver_rating();
 if (a->>'average')::numeric<>4 or (a->>'rating_count')::int<>2 or (a->>'completed')::int<>2 then raise exception 'driver aggregate incorrect';end if;
 begin perform public.admin_driver_ranking();raise exception 'driver accessed ranking';exception when insufficient_privilege then null;end;
end $$;
reset role;
select set_config('request.jwt.claim.sub',(select user_id::text from public.admin_users where role='owner' limit 1),true);
set local role authenticated;
do $$declare a jsonb;
begin
 a:=public.admin_driver_ranking();
 if not exists(select 1 from jsonb_array_elements(a) r where r->>'id'='8c3f6b11-628a-413b-8adc-0a7200000001' and (r->>'average')::numeric=4 and (r->>'rating_count')::int=2 and r->>'rank' is not null) then raise exception 'admin rank incorrect';end if;
 if not exists(select 1 from jsonb_array_elements(a) r where r->>'id'='8c3f6b11-628a-413b-8adc-0a7200000002' and r->>'rank' is null) then raise exception 'unrated driver ranked';end if;
end $$;
reset role;
rollback;
select 'PASS: driver rating ownership, one score, valid range, completed requirement, driver-only aggregate and admin ranking; rolled back' as result;