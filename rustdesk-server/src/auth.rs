use crate::database::{Database, UserRecord};
use chrono::{Duration, Utc};
use hbb_common::{anyhow::anyhow, bail, ResultType};
use jsonwebtoken::{decode, encode, DecodingKey, EncodingKey, Header, Validation};
use serde::{Deserialize, Serialize};

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct Claims {
    pub sub: String,
    pub username: String,
    pub role: String,
    pub device_id: String,
    pub jti: String,
    pub exp: usize,
}

#[derive(Debug, Clone)]
pub struct VerifiedAuth {
    pub claims: Claims,
    pub user: UserRecord,
}

pub fn validate_username(username: &str) -> ResultType<String> {
    let trimmed = username.trim();
    if trimmed.len() < 3 || trimmed.len() > 64 {
        bail!("Username must be between 3 and 64 characters");
    }
    if !trimmed
        .chars()
        .all(|c| c.is_ascii_alphanumeric() || matches!(c, '_' | '.' | '-'))
    {
        bail!("Username may only contain letters, digits, '_', '.', and '-'");
    }
    Ok(trimmed.to_owned())
}

pub fn validate_password(password: &str) -> ResultType<()> {
    if password.len() < 6 {
        bail!("Password must be at least 6 characters");
    }
    if password.len() > 128 {
        bail!("Password must be at most 128 characters");
    }
    Ok(())
}

pub fn validate_role(role: &str) -> ResultType<&'static str> {
    match role.trim() {
        "admin" => Ok("admin"),
        "user" => Ok("user"),
        other => bail!("Invalid role '{}': expected 'admin' or 'user'", other),
    }
}

pub fn hash_password(password: &str) -> ResultType<String> {
    validate_password(password)?;
    Ok(bcrypt::hash(password, bcrypt::DEFAULT_COST)?)
}

pub fn verify_password(password: &str, password_hash: &str) -> bool {
    bcrypt::verify(password, password_hash).unwrap_or(false)
}

#[derive(Clone)]
pub struct AuthService {
    db: Database,
    jwt_secret: String,
}

impl AuthService {
    pub async fn from_db(db: Database) -> ResultType<Self> {
        let jwt_secret = db.get_or_create_jwt_secret().await?;
        Ok(Self { db, jwt_secret })
    }

    pub fn new_with_secret(db: Database, jwt_secret: String) -> Self {
        Self { db, jwt_secret }
    }

    pub async fn issue_token(
        &self,
        user: &UserRecord,
        device_id: &str,
        device_uuid: &str,
    ) -> ResultType<String> {
        if user.status != 1 {
            bail!("Account is disabled");
        }
        let jti = uuid::Uuid::new_v4().to_string();
        let expires_at = (Utc::now() + Duration::days(30)).timestamp();
        self.db
            .create_session(&jti, &user.id, device_id, device_uuid, expires_at)
            .await?;
        if !device_id.is_empty() {
            self.db
                .revoke_other_sessions_for_device(device_id, &jti)
                .await?;
        }
        let claims = Claims {
            sub: user.id.clone(),
            username: user.username.clone(),
            role: user.role.clone(),
            device_id: device_id.to_owned(),
            jti,
            exp: expires_at as usize,
        };
        let token = encode(
            &Header::default(),
            &claims,
            &EncodingKey::from_secret(self.jwt_secret.as_bytes()),
        )?;
        Ok(token)
    }

    pub async fn verify_token(&self, token: &str) -> ResultType<VerifiedAuth> {
        let token = token.trim();
        if token.is_empty() {
            bail!("Missing authentication token");
        }
        let data = decode::<Claims>(
            token,
            &DecodingKey::from_secret(self.jwt_secret.as_bytes()),
            &Validation::default(),
        )
        .map_err(|e| anyhow!("Invalid authentication token: {}", e))?;
        let claims = data.claims;
        if !self.db.is_session_active(&claims.jti).await? {
            bail!("Session has been revoked or expired");
        }
        let user = self
            .db
            .get_user_by_id(&claims.sub)
            .await?
            .ok_or_else(|| anyhow!("Account does not exist"))?;
        if user.status != 1 {
            bail!("Account is disabled");
        }
        Ok(VerifiedAuth { claims, user })
    }

    pub async fn verify_same_account_access(
        &self,
        caller_token: &str,
        target_device_id: &str,
    ) -> ResultType<VerifiedAuth> {
        let verified = self.verify_token(caller_token).await?;
        if target_device_id.trim().is_empty() {
            bail!("Target device ID is required");
        }
        let target_binding = self
            .db
            .get_device_binding(target_device_id)
            .await?
            .ok_or_else(|| anyhow!("Target device is not logged in"))?;
        if target_binding.user_id != verified.user.id {
            bail!("Target device does not belong to your account");
        }
        if !verified.claims.device_id.is_empty() {
            let caller_binding = self
                .db
                .get_device_binding(&verified.claims.device_id)
                .await?
                .ok_or_else(|| anyhow!("Caller device is no longer bound"))?;
            if caller_binding.user_id != verified.user.id {
                bail!("Caller device binding mismatch");
            }
        }
        Ok(verified)
    }

    pub async fn verify_peer_connect(
        &self,
        peer_token: &str,
        my_token: &str,
        from_id: &str,
        to_id: &str,
    ) -> ResultType<VerifiedAuth> {
        let peer_auth = self
            .verify_token(peer_token)
            .await
            .map_err(|e| anyhow!("Caller authentication failed: {}", e))?;
        let my_auth = self
            .verify_token(my_token)
            .await
            .map_err(|e| anyhow!("Target device authentication failed: {}", e))?;

        if peer_auth.user.id != my_auth.user.id {
            bail!("Access denied: devices belong to different accounts");
        }
        if !from_id.trim().is_empty() {
            let from_binding = self
                .db
                .get_device_binding(from_id)
                .await?
                .ok_or_else(|| anyhow!("Caller device is not bound to an account"))?;
            if from_binding.user_id != my_auth.user.id {
                bail!("Access denied: caller device is bound to another account");
            }
            if !peer_auth.claims.device_id.is_empty() && peer_auth.claims.device_id != from_id {
                bail!("Access denied: caller device ID mismatch");
            }
        }
        if !to_id.trim().is_empty() {
            let to_binding = self
                .db
                .get_device_binding(to_id)
                .await?
                .ok_or_else(|| anyhow!("Target device is not bound to an account"))?;
            if to_binding.user_id != my_auth.user.id {
                bail!("Access denied: target device is bound to another account");
            }
            if !my_auth.claims.device_id.is_empty() && my_auth.claims.device_id != to_id {
                bail!("Access denied: target device ID mismatch");
            }
        }
        Ok(peer_auth)
    }
}
