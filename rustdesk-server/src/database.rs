use async_trait::async_trait;
use chrono::Utc;
use hbb_common::{log, ResultType};
use serde::{Deserialize, Serialize};
use sqlx::{
    sqlite::SqliteConnectOptions, ConnectOptions, Connection, Error as SqlxError, Row,
    SqliteConnection,
};
use std::{ops::DerefMut, path::Path, str::FromStr};
//use sqlx::postgres::PgPoolOptions;
//use sqlx::mysql::MySqlPoolOptions;

type Pool = deadpool::managed::Pool<DbPool>;

pub struct DbPool {
    url: String,
}

#[async_trait]
impl deadpool::managed::Manager for DbPool {
    type Type = SqliteConnection;
    type Error = SqlxError;
    async fn create(&self) -> Result<SqliteConnection, SqlxError> {
        let mut opt = SqliteConnectOptions::from_str(&self.url).unwrap();
        opt.log_statements(log::LevelFilter::Debug);
        SqliteConnection::connect_with(&opt).await
    }
    async fn recycle(
        &self,
        obj: &mut SqliteConnection,
    ) -> deadpool::managed::RecycleResult<SqlxError> {
        Ok(obj.ping().await?)
    }
}

#[derive(Clone)]
pub struct Database {
    pool: Pool,
}

#[derive(Default)]
pub struct Peer {
    pub guid: Vec<u8>,
    pub id: String,
    pub uuid: Vec<u8>,
    pub pk: Vec<u8>,
    pub user: Option<Vec<u8>>,
    pub info: String,
    pub status: Option<i64>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct UserRecord {
    pub id: String,
    pub username: String,
    #[serde(skip_serializing)]
    pub password_hash: String,
    pub role: String,
    pub status: i64,
    pub created_at: String,
    pub updated_at: String,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct UserSummary {
    pub id: String,
    pub username: String,
    pub role: String,
    pub status: i64,
    pub created_at: String,
    pub updated_at: String,
    pub device_count: i64,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct DeviceBinding {
    pub device_id: String,
    pub user_id: String,
    pub username: String,
    pub uuid: String,
    pub hostname: String,
    pub os: String,
    pub sys_username: String,
    pub client_version: String,
    pub last_ip: String,
    pub last_seen_at: i64,
    pub bound_at: String,
    #[serde(skip_serializing)]
    pub disconnect_pending: i64,
}

impl Database {
    pub async fn new(url: &str) -> ResultType<Database> {
        if let Some(parent) = Path::new(url).parent() {
            if !parent.as_os_str().is_empty() {
                std::fs::create_dir_all(parent).ok();
            }
        }
        if !std::path::Path::new(url).exists() {
            std::fs::File::create(url).ok();
        }
        let n: usize = std::env::var("MAX_DATABASE_CONNECTIONS")
            .unwrap_or_else(|_| "1".to_owned())
            .parse()
            .unwrap_or(1);
        log::debug!("MAX_DATABASE_CONNECTIONS={}", n);
        let pool = Pool::new(
            DbPool {
                url: url.to_owned(),
            },
            n,
        );
        let _ = pool.get().await?; // test
        let db = Database { pool };
        db.create_tables().await?;
        Ok(db)
    }

    async fn create_tables(&self) -> ResultType<()> {
        sqlx::query!(
            "
            create table if not exists peer (
                guid blob primary key not null,
                id varchar(100) not null,
                uuid blob not null,
                pk blob not null,
                created_at datetime not null default(current_timestamp),
                user blob,
                status tinyint,
                note varchar(300),
                info text not null
            ) without rowid;
            create unique index if not exists index_peer_id on peer (id);
            create index if not exists index_peer_user on peer (user);
            create index if not exists index_peer_created_at on peer (created_at);
            create index if not exists index_peer_status on peer (status);
        "
        )
        .execute(self.pool.get().await?.deref_mut())
        .await?;

        sqlx::query("PRAGMA journal_mode = WAL; PRAGMA busy_timeout = 5000;")
            .execute(self.pool.get().await?.deref_mut())
            .await?;

        sqlx::query(
            "
            create table if not exists users (
                id text primary key not null,
                username text not null unique,
                password_hash text not null,
                role text not null default 'user',
                status integer not null default 1,
                created_at text not null,
                updated_at text not null
            );
            create table if not exists user_sessions (
                jti text primary key not null,
                user_id text not null,
                device_id text not null,
                device_uuid text not null,
                revoked integer not null default 0,
                expires_at integer not null,
                created_at text not null
            );
            create index if not exists index_user_sessions_user on user_sessions (user_id);
            create index if not exists index_user_sessions_device on user_sessions (device_id);
            create table if not exists device_bindings (
                device_id text primary key not null,
                user_id text not null,
                uuid text not null default '',
                hostname text not null default '',
                os text not null default '',
                sys_username text not null default '',
                client_version text not null default '',
                last_ip text not null default '',
                last_seen_at integer not null default 0,
                bound_at text not null,
                disconnect_pending integer not null default 0
            );
            create index if not exists index_device_bindings_user on device_bindings (user_id);
            create table if not exists server_meta (
                k text primary key not null,
                v text not null
            );
            create table if not exists pending_device_disconnects (
                device_id text primary key not null,
                created_at text not null
            );
            ",
        )
        .execute(self.pool.get().await?.deref_mut())
        .await?;

        let _ = sqlx::query(
            "alter table device_bindings add column disconnect_pending integer not null default 0",
        )
        .execute(self.pool.get().await?.deref_mut())
        .await;

        Ok(())
    }

    pub async fn get_peer(&self, id: &str) -> ResultType<Option<Peer>> {
        Ok(sqlx::query_as!(
            Peer,
            "select guid, id, uuid, pk, user, status, info from peer where id = ?",
            id
        )
        .fetch_optional(self.pool.get().await?.deref_mut())
        .await?)
    }

    pub async fn insert_peer(
        &self,
        id: &str,
        uuid: &[u8],
        pk: &[u8],
        info: &str,
    ) -> ResultType<Vec<u8>> {
        let guid = uuid::Uuid::new_v4().as_bytes().to_vec();
        sqlx::query!(
            "insert into peer(guid, id, uuid, pk, info) values(?, ?, ?, ?, ?)",
            guid,
            id,
            uuid,
            pk,
            info
        )
        .execute(self.pool.get().await?.deref_mut())
        .await?;
        Ok(guid)
    }

    pub async fn update_pk(
        &self,
        guid: &Vec<u8>,
        id: &str,
        pk: &[u8],
        info: &str,
    ) -> ResultType<()> {
        sqlx::query!(
            "update peer set id=?, pk=?, info=? where guid=?",
            id,
            pk,
            info,
            guid
        )
        .execute(self.pool.get().await?.deref_mut())
        .await?;
        Ok(())
    }

    pub async fn get_or_create_jwt_secret(&self) -> ResultType<String> {
        let row = sqlx::query("select v from server_meta where k = 'jwt_secret'")
            .fetch_optional(self.pool.get().await?.deref_mut())
            .await?;
        if let Some(row) = row {
            return Ok(row.try_get("v")?);
        }
        let secret = format!("{}{}", uuid::Uuid::new_v4(), uuid::Uuid::new_v4());
        sqlx::query("insert or ignore into server_meta (k, v) values ('jwt_secret', ?)")
            .bind(&secret)
            .execute(self.pool.get().await?.deref_mut())
            .await?;
        let row = sqlx::query("select v from server_meta where k = 'jwt_secret'")
            .fetch_one(self.pool.get().await?.deref_mut())
            .await?;
        Ok(row.try_get("v")?)
    }

    pub async fn create_user(
        &self,
        username: &str,
        password_hash: &str,
        role: &str,
    ) -> ResultType<UserRecord> {
        let id = uuid::Uuid::new_v4().to_string();
        let now = Utc::now().to_rfc3339();
        sqlx::query(
            "insert into users (id, username, password_hash, role, status, created_at, updated_at) values (?, ?, ?, ?, 1, ?, ?)",
        )
        .bind(&id)
        .bind(username)
        .bind(password_hash)
        .bind(role)
        .bind(&now)
        .bind(&now)
        .execute(self.pool.get().await?.deref_mut())
        .await?;
        Ok(UserRecord {
            id,
            username: username.to_owned(),
            password_hash: password_hash.to_owned(),
            role: role.to_owned(),
            status: 1,
            created_at: now.clone(),
            updated_at: now,
        })
    }

    pub async fn get_user_by_username(&self, username: &str) -> ResultType<Option<UserRecord>> {
        let row = sqlx::query(
            "select id, username, password_hash, role, status, created_at, updated_at from users where username = ?",
        )
        .bind(username)
        .fetch_optional(self.pool.get().await?.deref_mut())
        .await?;
        Ok(row.map(|r| row_to_user(&r)).transpose()?)
    }

    pub async fn get_user_by_id(&self, user_id: &str) -> ResultType<Option<UserRecord>> {
        let row = sqlx::query(
            "select id, username, password_hash, role, status, created_at, updated_at from users where id = ?",
        )
        .bind(user_id)
        .fetch_optional(self.pool.get().await?.deref_mut())
        .await?;
        Ok(row.map(|r| row_to_user(&r)).transpose()?)
    }

    pub async fn list_users(&self) -> ResultType<Vec<UserSummary>> {
        let rows = sqlx::query(
            "select u.id, u.username, u.role, u.status, u.created_at, u.updated_at, \
             (select count(*) from device_bindings d where d.user_id = u.id) as device_count \
             from users u order by u.created_at asc",
        )
        .fetch_all(self.pool.get().await?.deref_mut())
        .await?;
        let mut out = Vec::with_capacity(rows.len());
        for r in rows {
            out.push(UserSummary {
                id: r.try_get("id")?,
                username: r.try_get("username")?,
                role: r.try_get("role")?,
                status: r.try_get("status")?,
                created_at: r.try_get("created_at")?,
                updated_at: r.try_get("updated_at")?,
                device_count: r.try_get("device_count")?,
            });
        }
        Ok(out)
    }

    pub async fn count_users(&self) -> ResultType<i64> {
        let row = sqlx::query("select count(*) as cnt from users")
            .fetch_one(self.pool.get().await?.deref_mut())
            .await?;
        Ok(row.try_get("cnt")?)
    }

    pub async fn count_active_admins(&self) -> ResultType<i64> {
        let row = sqlx::query("select count(*) as cnt from users where role = 'admin' and status = 1")
            .fetch_one(self.pool.get().await?.deref_mut())
            .await?;
        Ok(row.try_get("cnt")?)
    }

    pub async fn has_admin_user(&self) -> ResultType<bool> {
        let row = sqlx::query("select count(*) as cnt from users where role = 'admin'")
            .fetch_one(self.pool.get().await?.deref_mut())
            .await?;
        let cnt: i64 = row.try_get("cnt")?;
        Ok(cnt > 0)
    }

    pub async fn count_devices(&self) -> ResultType<i64> {
        let row = sqlx::query("select count(*) as cnt from device_bindings")
            .fetch_one(self.pool.get().await?.deref_mut())
            .await?;
        Ok(row.try_get("cnt")?)
    }

    pub async fn update_user_status_and_role(
        &self,
        user_id: &str,
        role: Option<&str>,
        status: Option<i64>,
    ) -> ResultType<()> {
        let now = Utc::now().to_rfc3339();
        if let Some(r) = role {
            sqlx::query("update users set role = ?, updated_at = ? where id = ?")
                .bind(r)
                .bind(&now)
                .bind(user_id)
                .execute(self.pool.get().await?.deref_mut())
                .await?;
        }
        if let Some(s) = status {
            sqlx::query("update users set status = ?, updated_at = ? where id = ?")
                .bind(s)
                .bind(&now)
                .bind(user_id)
                .execute(self.pool.get().await?.deref_mut())
                .await?;
            if s == 0 {
                self.revoke_sessions_by_user(user_id).await?;
                self.mark_user_devices_disconnect(user_id).await?;
            }
        }
        Ok(())
    }

    pub async fn update_user_password(&self, user_id: &str, password_hash: &str) -> ResultType<()> {
        let now = Utc::now().to_rfc3339();
        sqlx::query("update users set password_hash = ?, updated_at = ? where id = ?")
            .bind(password_hash)
            .bind(&now)
            .bind(user_id)
            .execute(self.pool.get().await?.deref_mut())
            .await?;
        Ok(())
    }

    pub async fn delete_user(&self, user_id: &str) -> ResultType<()> {
        let mut conn = self.pool.get().await?;
        sqlx::query("delete from user_sessions where user_id = ?")
            .bind(user_id)
            .execute(conn.deref_mut())
            .await?;
        sqlx::query("delete from device_bindings where user_id = ?")
            .bind(user_id)
            .execute(conn.deref_mut())
            .await?;
        sqlx::query("delete from users where id = ?")
            .bind(user_id)
            .execute(conn.deref_mut())
            .await?;
        Ok(())
    }

    pub async fn create_session(
        &self,
        jti: &str,
        user_id: &str,
        device_id: &str,
        device_uuid: &str,
        expires_at: i64,
    ) -> ResultType<()> {
        let now = Utc::now().to_rfc3339();
        sqlx::query(
            "insert into user_sessions (jti, user_id, device_id, device_uuid, revoked, expires_at, created_at) \
             values (?, ?, ?, ?, 0, ?, ?)",
        )
        .bind(jti)
        .bind(user_id)
        .bind(device_id)
        .bind(device_uuid)
        .bind(expires_at)
        .bind(&now)
        .execute(self.pool.get().await?.deref_mut())
        .await?;
        Ok(())
    }

    pub async fn is_session_active(&self, jti: &str) -> ResultType<bool> {
        let now = Utc::now().timestamp();
        let row = sqlx::query(
            "select revoked, expires_at from user_sessions where jti = ?",
        )
        .bind(jti)
        .fetch_optional(self.pool.get().await?.deref_mut())
        .await?;
        if let Some(row) = row {
            let revoked: i64 = row.try_get("revoked")?;
            let expires_at: i64 = row.try_get("expires_at")?;
            Ok(revoked == 0 && expires_at > now)
        } else {
            Ok(false)
        }
    }

    pub async fn revoke_session(&self, jti: &str) -> ResultType<()> {
        sqlx::query("update user_sessions set revoked = 1 where jti = ?")
            .bind(jti)
            .execute(self.pool.get().await?.deref_mut())
            .await?;
        Ok(())
    }

    pub async fn revoke_sessions_by_user(&self, user_id: &str) -> ResultType<()> {
        sqlx::query("update user_sessions set revoked = 1 where user_id = ?")
            .bind(user_id)
            .execute(self.pool.get().await?.deref_mut())
            .await?;
        Ok(())
    }

    pub async fn revoke_sessions_by_device(&self, device_id: &str) -> ResultType<()> {
        sqlx::query("update user_sessions set revoked = 1 where device_id = ?")
            .bind(device_id)
            .execute(self.pool.get().await?.deref_mut())
            .await?;
        Ok(())
    }

    pub async fn revoke_other_sessions_for_device(
        &self,
        device_id: &str,
        keep_jti: &str,
    ) -> ResultType<()> {
        sqlx::query("update user_sessions set revoked = 1 where device_id = ? and jti != ?")
            .bind(device_id)
            .bind(keep_jti)
            .execute(self.pool.get().await?.deref_mut())
            .await?;
        Ok(())
    }

    pub async fn bind_device(
        &self,
        device_id: &str,
        user_id: &str,
        uuid: &str,
        hostname: &str,
        os: &str,
        sys_username: &str,
        client_version: &str,
        last_ip: &str,
    ) -> ResultType<()> {
        let now_ts = Utc::now().timestamp();
        let now_str = Utc::now().to_rfc3339();
        sqlx::query(
            "insert into device_bindings (device_id, user_id, uuid, hostname, os, sys_username, client_version, last_ip, last_seen_at, bound_at, disconnect_pending) \
             values (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, 0) \
             on conflict(device_id) do update set \
             user_id = excluded.user_id, \
             uuid = case when excluded.uuid != '' then excluded.uuid else device_bindings.uuid end, \
             hostname = case when excluded.hostname != '' then excluded.hostname else device_bindings.hostname end, \
             os = case when excluded.os != '' then excluded.os else device_bindings.os end, \
             sys_username = case when excluded.sys_username != '' then excluded.sys_username else device_bindings.sys_username end, \
             client_version = case when excluded.client_version != '' then excluded.client_version else device_bindings.client_version end, \
             last_ip = case when excluded.last_ip != '' then excluded.last_ip else device_bindings.last_ip end, \
             last_seen_at = excluded.last_seen_at, \
             bound_at = excluded.bound_at, \
             disconnect_pending = 0",
        )
        .bind(device_id)
        .bind(user_id)
        .bind(uuid)
        .bind(hostname)
        .bind(os)
        .bind(sys_username)
        .bind(client_version)
        .bind(last_ip)
        .bind(now_ts)
        .bind(&now_str)
        .execute(self.pool.get().await?.deref_mut())
        .await?;
        sqlx::query("delete from pending_device_disconnects where device_id = ?")
            .bind(device_id)
            .execute(self.pool.get().await?.deref_mut())
            .await?;
        Ok(())
    }

    pub async fn get_device_binding(&self, device_id: &str) -> ResultType<Option<DeviceBinding>> {
        let row = sqlx::query(
            "select d.device_id, d.user_id, coalesce(u.username, '') as username, d.uuid, d.hostname, d.os, \
             d.sys_username, d.client_version, d.last_ip, d.last_seen_at, d.bound_at, d.disconnect_pending \
             from device_bindings d left join users u on d.user_id = u.id where d.device_id = ?",
        )
        .bind(device_id)
        .fetch_optional(self.pool.get().await?.deref_mut())
        .await?;
        Ok(row.map(|r| row_to_device_binding(&r)).transpose()?)
    }

    pub async fn list_devices_by_user(&self, user_id: &str) -> ResultType<Vec<DeviceBinding>> {
        let rows = sqlx::query(
            "select d.device_id, d.user_id, coalesce(u.username, '') as username, d.uuid, d.hostname, d.os, \
             d.sys_username, d.client_version, d.last_ip, d.last_seen_at, d.bound_at, d.disconnect_pending \
             from device_bindings d left join users u on d.user_id = u.id \
             where d.user_id = ? order by d.last_seen_at desc",
        )
        .bind(user_id)
        .fetch_all(self.pool.get().await?.deref_mut())
        .await?;
        let mut out = Vec::with_capacity(rows.len());
        for r in rows {
            out.push(row_to_device_binding(&r)?);
        }
        Ok(out)
    }

    pub async fn list_all_devices(&self) -> ResultType<Vec<DeviceBinding>> {
        let rows = sqlx::query(
            "select d.device_id, d.user_id, coalesce(u.username, '') as username, d.uuid, d.hostname, d.os, \
             d.sys_username, d.client_version, d.last_ip, d.last_seen_at, d.bound_at, d.disconnect_pending \
             from device_bindings d left join users u on d.user_id = u.id \
             order by d.last_seen_at desc",
        )
        .fetch_all(self.pool.get().await?.deref_mut())
        .await?;
        let mut out = Vec::with_capacity(rows.len());
        for r in rows {
            out.push(row_to_device_binding(&r)?);
        }
        Ok(out)
    }

    pub async fn update_device_sysinfo(
        &self,
        device_id: &str,
        uuid: &str,
        hostname: &str,
        os: &str,
        sys_username: &str,
        client_version: &str,
        last_ip: &str,
    ) -> ResultType<bool> {
        let now_ts = Utc::now().timestamp();
        let res = sqlx::query(
            "update device_bindings set \
             uuid = case when ? != '' then ? else uuid end, \
             hostname = case when ? != '' then ? else hostname end, \
             os = case when ? != '' then ? else os end, \
             sys_username = case when ? != '' then ? else sys_username end, \
             client_version = case when ? != '' then ? else client_version end, \
             last_ip = case when ? != '' then ? else last_ip end, \
             last_seen_at = ? \
             where device_id = ?",
        )
        .bind(uuid)
        .bind(uuid)
        .bind(hostname)
        .bind(hostname)
        .bind(os)
        .bind(os)
        .bind(sys_username)
        .bind(sys_username)
        .bind(client_version)
        .bind(client_version)
        .bind(last_ip)
        .bind(last_ip)
        .bind(now_ts)
        .bind(device_id)
        .execute(self.pool.get().await?.deref_mut())
        .await?;
        Ok(res.rows_affected() > 0)
    }

    pub async fn touch_device_seen(&self, device_id: &str, last_ip: &str) -> ResultType<()> {
        let now_ts = Utc::now().timestamp();
        sqlx::query(
            "update device_bindings set last_seen_at = ?, \
             last_ip = case when ? != '' then ? else last_ip end \
             where device_id = ?",
        )
        .bind(now_ts)
        .bind(last_ip)
        .bind(last_ip)
        .bind(device_id)
        .execute(self.pool.get().await?.deref_mut())
        .await?;
        Ok(())
    }

    pub async fn unbind_device(&self, device_id: &str) -> ResultType<()> {
        self.revoke_sessions_by_device(device_id).await?;
        sqlx::query("delete from device_bindings where device_id = ?")
            .bind(device_id)
            .execute(self.pool.get().await?.deref_mut())
            .await?;
        Ok(())
    }

    pub async fn mark_device_disconnect(&self, device_id: &str) -> ResultType<()> {
        self.revoke_sessions_by_device(device_id).await?;
        let now_str = chrono::Utc::now().to_rfc3339();
        sqlx::query(
            "insert or replace into pending_device_disconnects (device_id, created_at) values (?, ?)",
        )
        .bind(device_id)
        .bind(&now_str)
        .execute(self.pool.get().await?.deref_mut())
        .await?;
        sqlx::query("update device_bindings set disconnect_pending = 1 where device_id = ?")
            .bind(device_id)
            .execute(self.pool.get().await?.deref_mut())
            .await?;
        Ok(())
    }

    pub async fn mark_user_devices_disconnect(&self, user_id: &str) -> ResultType<()> {
        let now_str = chrono::Utc::now().to_rfc3339();
        sqlx::query(
            "insert or replace into pending_device_disconnects (device_id, created_at) \
             select device_id, ? from device_bindings where user_id = ?",
        )
        .bind(&now_str)
        .bind(user_id)
        .execute(self.pool.get().await?.deref_mut())
        .await?;
        sqlx::query("update device_bindings set disconnect_pending = 1 where user_id = ?")
            .bind(user_id)
            .execute(self.pool.get().await?.deref_mut())
            .await?;
        Ok(())
    }

    pub async fn take_device_disconnect_pending(&self, device_id: &str) -> ResultType<bool> {
        let pending_row = sqlx::query(
            "select device_id from pending_device_disconnects where device_id = ?",
        )
        .bind(device_id)
        .fetch_optional(self.pool.get().await?.deref_mut())
        .await?;
        if pending_row.is_some() {
            sqlx::query("delete from pending_device_disconnects where device_id = ?")
                .bind(device_id)
                .execute(self.pool.get().await?.deref_mut())
                .await?;
            sqlx::query("update device_bindings set disconnect_pending = 0 where device_id = ?")
                .bind(device_id)
                .execute(self.pool.get().await?.deref_mut())
                .await?;
            return Ok(true);
        }

        let row = sqlx::query(
            "select disconnect_pending from device_bindings where device_id = ?",
        )
        .bind(device_id)
        .fetch_optional(self.pool.get().await?.deref_mut())
        .await?;
        if let Some(row) = row {
            let pending: i64 = row.try_get("disconnect_pending")?;
            if pending != 0 {
                sqlx::query("update device_bindings set disconnect_pending = 0 where device_id = ?")
                    .bind(device_id)
                    .execute(self.pool.get().await?.deref_mut())
                    .await?;
                return Ok(true);
            }
        }
        Ok(false)
    }
}

fn row_to_user(r: &sqlx::sqlite::SqliteRow) -> ResultType<UserRecord> {
    Ok(UserRecord {
        id: r.try_get("id")?,
        username: r.try_get("username")?,
        password_hash: r.try_get("password_hash")?,
        role: r.try_get("role")?,
        status: r.try_get("status")?,
        created_at: r.try_get("created_at")?,
        updated_at: r.try_get("updated_at")?,
    })
}

fn row_to_device_binding(r: &sqlx::sqlite::SqliteRow) -> ResultType<DeviceBinding> {
    Ok(DeviceBinding {
        device_id: r.try_get("device_id")?,
        user_id: r.try_get("user_id")?,
        username: r.try_get("username")?,
        uuid: r.try_get("uuid")?,
        hostname: r.try_get("hostname")?,
        os: r.try_get("os")?,
        sys_username: r.try_get("sys_username")?,
        client_version: r.try_get("client_version")?,
        last_ip: r.try_get("last_ip")?,
        last_seen_at: r.try_get("last_seen_at")?,
        bound_at: r.try_get("bound_at")?,
        disconnect_pending: r.try_get("disconnect_pending")?,
    })
}

#[cfg(test)]
mod tests {
    use hbb_common::tokio;
    #[test]
    fn test_insert() {
        insert();
    }

    #[tokio::main(flavor = "multi_thread")]
    async fn insert() {
        let db = super::Database::new("test.sqlite3").await.unwrap();
        let mut jobs = vec![];
        for i in 0..10000 {
            let cloned = db.clone();
            let id = i.to_string();
            let a = tokio::spawn(async move {
                let empty_vec = Vec::new();
                cloned
                    .insert_peer(&id, &empty_vec, &empty_vec, "")
                    .await
                    .unwrap();
            });
            jobs.push(a);
        }
        for i in 0..10000 {
            let cloned = db.clone();
            let id = i.to_string();
            let a = tokio::spawn(async move {
                cloned.get_peer(&id).await.unwrap();
            });
            jobs.push(a);
        }
        hbb_common::futures::future::join_all(jobs).await;
    }
}
