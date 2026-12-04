begin;
-- Create disposable users and customers, never retain test records.
insert into auth.users(id,email,email_confirmed_at,aud,role) values
 ('8c3f6b11-628a-413b-8adc-0a7000000001','booking-test-a@example.invalid',now(),'authenticated','authenticated'),
 ('8c3f6b11-628a-413b-8adc-0a7000000002','booking-test-b@example.invalid',now(),'authenticated','authenticated'),
 ('8c3f6b11-628a-413b-8adc-0a7000000003','booking-test-c@example.invalid',now(),'authenticated','authenticated');
insert into public.customers(id,file_no,first_name,last_name,phone,address,account_user_id,email) values
 ('8c3f6b11-628a-413b-8adc-0a7100000001',900004991,'Test','A','test-900004991','TEST','8c3f6b11-628a-413b-8adc-0a7000000001','booking-test-a@example.invalid'),
 ('8c3f6b11-628a-413b-8adc-0a7100000002',900004992,'Test','B','test-900004992','TEST','8c3f6b11-628a-413b-8adc-0a7000000002','booking-test-b@example.invalid'),
 ('8c3f6b11-628a-413b-8adc-0a7100000003',900004993,'Test','C','test-900004993','TEST','8c3f6b11-628a-413b-8adc-0a7000000003','booking-test-c@example.invalid');
select set_config('zayeat.test_booking_date',(select d::text from (select (now() at time zone 'Asia/Tehran')::date + i d from generate_series(20,30) i) dates where extract(dow from d) not in (4,5) and not exists(select 1 from public.customer_requests r where r.preferred_date=d) and not exists(select 1 from zayeat_booking.capacity c where c.booking_date=d) limit 1),true);
select set_config('zayeat.test_holiday',(select d::text from (select (now() at time zone 'Asia/Tehran')::date + i d from generate_series(1,7) i) dates where extract(dow from d) in (4,5) limit 1),true);
do $$ begin
 if has_function_privilege('anon','public.collection_booking_availability(date)','EXECUTE') or has_table_privilege('authenticated','zayeat_booking.capacity','UPDATE') then raise exception 'booking access exposed';end if;
 if nullif(current_setting('zayeat.test_booking_date',true),'') is null then raise exception 'no vacant fixture date';end if;
end $$;
set local role authenticated;
do $$
declare d date:=current_setting('zayeat.test_booking_date')::date;holiday date:=current_setting('zayeat.test_holiday')::date;v jsonb;i uuid;
begin
 perform set_config('request.jwt.claim.sub','8c3f6b11-628a-413b-8adc-0a7000000001',true);
 v:=public.collection_booking_availability(d);
 if (v->0->>'remaining')::int<>1 then raise exception 'default capacity incorrect';end if;
 if (public.collection_booking_availability(holiday)->0->>'open')::boolean then raise exception 'holiday open';end if;
 begin perform public.admin_collection_booking_capacity(d,'صبح',2);raise exception 'customer changed capacity';exception when insufficient_privilege then null;end;
 i:=public.submit_customer_request_with_schedule('test-900004991','[{"name":"test","count":1}]',null,d,'صبح');
 if i is null then raise exception 'booking not created';end if;
 if (public.collection_booking_availability(d)->0->>'remaining')::int<>0 then raise exception 'booked capacity not counted';end if;
 perform set_config('request.jwt.claim.sub','8c3f6b11-628a-413b-8adc-0a7000000002',true);
 begin perform public.submit_customer_request_with_schedule('test-900004992','[{"name":"test","count":1}]',null,d,'صبح');raise exception 'overbooking accepted';exception when others then if sqlerrm<>'ظرفیت این نوبت تکمیل است؛ نوبت دیگری انتخاب کنید' then raise;end if;end;
 begin perform public.submit_customer_request_with_schedule('test-900004992','[{"name":"test","count":1}]',null,holiday,'صبح');raise exception 'holiday booking accepted';exception when others then if sqlerrm<>'نوبت در ساعت کاری و ۳۰ روز آینده انتخاب شود' then raise;end if;end;
 perform set_config('request.jwt.claim.sub','8c3f6b11-628a-413b-8adc-0a7000000003',true);
 if public.submit_customer_request_with_schedule('test-900004993','[{"name":"test","count":1}]',null,null,null) is null then raise exception 'unscheduled request broken';end if;
end $$;
reset role;
do $$ begin
 if exists(select 1 from public.customer_requests where customer_id='8c3f6b11-628a-413b-8adc-0a7100000002') then raise exception 'failed reservation left an orphan request';end if;
end $$;
select set_config('request.jwt.claim.sub',(select user_id::text from public.admin_users where role='owner' limit 1),true);
set local role authenticated;
do $$ declare d date:=current_setting('zayeat.test_booking_date')::date;v jsonb;
begin
 begin perform public.admin_collection_booking_capacity(d,'صبح',0);raise exception 'capacity below used accepted';exception when others then if sqlerrm<>'ظرفیت نمی‌تواند کمتر از نوبت‌های ثبت‌شده باشد' then raise;end if;end;
 v:=public.admin_collection_booking_capacity(d,'صبح',2);
 if (v->0->>'capacity')::int<>2 or (v->0->>'remaining')::int<>1 then raise exception 'capacity update failed';end if;
 perform set_config('request.jwt.claim.sub','8c3f6b11-628a-413b-8adc-0a7000000002',true);
 if public.submit_customer_request_with_schedule('test-900004992','[{"name":"test","count":1}]',null,d,'صبح') is null then raise exception 'second reservation failed';end if;
end $$;
reset role;
update public.customer_requests set status='rejected' where customer_id='8c3f6b11-628a-413b-8adc-0a7100000001';
set local role authenticated;
do $$ begin
 if (public.collection_booking_availability(current_setting('zayeat.test_booking_date')::date)->0->>'remaining')::int<>1 then raise exception 'rejection did not free capacity';end if;
end $$;
reset role;
rollback;
select 'PASS: booking defaults, authentication, manager capacity, no overbooking, closed day, atomic rollback, unscheduled flow and rejection release' as result;