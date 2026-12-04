-- =====================================================================
-- 마이그레이션 034 · 반납 예정일 연장 사유
--   - loans.extend_note: 마지막 연장 사유. 연장할 때마다 새로 적는다
--     (지난 사유는 activity_log 에 남아 [변경 이력]에서 볼 수 있다)
--   - 연장(반납 예정일을 뒤로 미룸)할 때 사유가 비어 있으면 막는다. 신청자·관리자 모두
--   - 신청자도 extend_note 칸을 바꿀 수 있게 허용 목록에 넣는다
--   - Teams 연장 알림에 사유를 함께 보낸다
-- 실행 위치: Supabase SQL Editor (033 실행 후 1회)
-- =====================================================================

begin;

alter table public.loans add column if not exists extend_note text not null default '';

-- 연장 검사와 허용 칸 (대상 글자가 없으면 멈춘다)
do $$
declare d text;
begin
  select pg_get_functiondef('private.guard_loan_update()'::regprocedure) into d;
  if (select count(*) from regexp_matches(d, '''return_place''\]', 'g')) <> 1
     or (select count(*) from regexp_matches(d, 'new.extension_count := old.extension_count \+ 1;', 'g')) <> 1 then
    raise exception 'guard_loan_update 에서 고칠 문장을 찾지 못했어요. 멈춥니다.';
  end if;
  d := replace(d, '''return_place'']', '''return_place'', ''extend_note'']');
  d := replace(d, 'new.extension_count := old.extension_count + 1;',
    'new.extend_note := left(trim(coalesce(new.extend_note, '''')), 300);
    if new.extend_note = '''' then
      raise exception ''연장 사유를 적어 주세요.'' using errcode = ''22023'';
    end if;
    new.extension_count := old.extension_count + 1;');
  execute d;
end $$;

-- Teams 연장 알림에 사유 (대상 글자가 없으면 멈춘다)
do $$
declare d text;
begin
  select pg_get_functiondef('private.notify_extend_cancel()'::regprocedure) into d;
  if (select count(*) from regexp_matches(d, ''' · 출고 전'' end', 'g')) <> 1 then
    raise exception 'notify_extend_cancel 에서 고칠 문장을 찾지 못했어요. 멈춥니다.';
  end if;
  execute replace(d, ''' · 출고 전'' end', ''' · 출고 전'' end, ''사유: '' || coalesce(nullif(new.extend_note, ''''), ''–'')');
end $$;

commit;

-- 확인: 3줄 모두 true 이면 정상
select 'extend_note column' as item, exists (select 1 from information_schema.columns where table_name = 'loans' and column_name = 'extend_note') as ok
union all select 'guard requires reason', (select pg_get_functiondef('private.guard_loan_update()'::regprocedure) like '%연장 사유를 적어 주세요%')
union all select 'teams shows reason', (select pg_get_functiondef('private.notify_extend_cancel()'::regprocedure) like '%사유: %');
