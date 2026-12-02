-- Removes the throwaway E2E accounts (native-e2e-*@spark.test) and everything they own.
-- Run: docker compose exec -T postgres psql -U videoproducer -v ON_ERROR_STOP=1 < cleanup-test-users.sql
-- Prints the asset URLs that were removed; delete only files the tests created
-- (asset rows can point at pre-existing user files, e.g. /uploads/thumbs/*).
--
-- Scoped variant: pass a POSIX regex in the psql variable `emails` to remove only some of
-- them (Tools/check.sh does this so a run deletes just the accounts it created itself):
--   … psql -U videoproducer -v ON_ERROR_STOP=1 -v emails='^native-e2e-chk1a2b3c-' < cleanup-test-users.sql
-- Whatever the regex, only native-e2e-*@spark.test accounts can ever match.
\if :{?emails}
\else
  \set emails '^native-e2e-'
\endif
begin;
create temp table tu as select id from users where email like 'native-e2e-%@spark.test' and email ~ :'emails';
create temp table tw as select id from workspaces where owner_id in (select id from tu);
create temp table tp as select id from projects where workspace_id in (select id from tw);
create temp table ta as select id, url, thumbnail_url from assets where workspace_id in (select id from tw) or created_by_id in (select id from tu) or project_id in (select id from tp);
select 'asset', id, url, coalesce(thumbnail_url, '') from ta;
select 'avatar', avatar_url from users where id in (select id from tu) and avatar_url is not null;
select 'version', v.url from asset_versions v where v.asset_id::text in (select id::text from ta);
select 'audio', a.url from audio_tracks a where a.project_id in (select id from tp);
select 'world3d', m.url from world3d_models m where m.workspace_id in (select id::text from tw);
delete from world3d_models where workspace_id in (select id::text from tw);
delete from generation_log where user_id in (select id from tu) or project_id in (select id from tp) or workspace_id in (select id from tw);
delete from prompt_history where user_id in (select id from tu);
delete from activity_log where user_id in (select id from tu);
-- Other rows that reference users without ON DELETE CASCADE (only the test users' rows).
delete from comments where user_id in (select id from tu) or resolved_by_id in (select id from tu);
update shots set assignee_id = null where assignee_id in (select id from tu);
delete from change_events where created_by_id in (select id from tu);
delete from project_chat_messages where user_id in (select id from tu);
delete from project_snapshots where created_by_id in (select id from tu);
delete from mood_boards where created_by_id in (select id from tu);
delete from style_references where created_by_id in (select id from tu);
delete from animatics where created_by_id in (select id from tu);
delete from radio_plays where created_by_id in (select id from tu);
-- Tables without cascades to projects/users/assets (phase 3 and 6 features).
delete from asset_versions where asset_id::text in (select id::text from ta) or created_by::text in (select id::text from tu);
delete from client_feedback where project_id::text in (select id::text from tp);
delete from share_links where project_id::text in (select id::text from tp) or created_by_id::text in (select id::text from tu);
delete from reference_pins where project_id::text in (select id::text from tp);
delete from time_entries where project_id::text in (select id::text from tp) or user_id::text in (select id::text from tu);
delete from export_presets where workspace_id::text in (select id::text from tw);
delete from takes where asset_id in (select id from ta);
delete from assets where id in (select id from ta);
delete from projects where id in (select id from tp);
delete from workspaces where id in (select id from tw);
delete from users where id in (select id from tu);
select 'remaining test users', count(*) from users where email like 'native-e2e-%' and email ~ :'emails';
commit;
