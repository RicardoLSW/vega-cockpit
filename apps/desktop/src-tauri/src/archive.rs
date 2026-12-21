//! User-enabled local black box. One bounded tail per recording, no raw frames.
use rusqlite::{params, Connection};
use serde::{Deserialize, Serialize};
use serde_json::Value;
use tauri::Manager;

#[derive(Serialize, Deserialize)]
pub struct Recording {
    id: i64,
    simulated: bool,
    stats: Value,
    history: Vec<Value>,
    #[serde(default)]
    incident: Vec<Value>,
    #[serde(default)]
    dropped: usize,
    log: Vec<Value>,
}
fn store(
    db: &mut Connection,
    mode: &str,
    record: Option<Recording>,
) -> Result<Vec<Recording>, &'static str> {
    let err = "本地记录读写失败";
    let tx = db.transaction().map_err(|_| err)?;
    match tx.query_row("PRAGMA user_version",[],|row|row.get::<_,i32>(0)).map_err(|_|err)? {
        0=> tx.execute_batch("CREATE TABLE recordings(id INTEGER PRIMARY KEY, body TEXT NOT NULL); PRAGMA user_version=1;").map_err(|_|err)?,
        1=>(),_=>return Err("不兼容的黑匣子版本"),
    }
    let mut output = Vec::new();
    match mode {
        "save" => {
            let data = record.ok_or(err)?;
            let body = serde_json::to_string(&data).map_err(|_| err)?;
            if data.history.len() > 61
                || data.incident.len() > 72
                || data.log.len() > 100
                || body.len() > 131072
            {
                return Err("记录超出上限");
            }
            tx.execute("INSERT INTO recordings(id,body) VALUES(?1,?2) ON CONFLICT(id) DO UPDATE SET body=excluded.body",params![data.id,body]).map_err(|_|err)?;
            tx.execute("DELETE FROM recordings WHERE id NOT IN (SELECT id FROM recordings ORDER BY id DESC LIMIT 10)",[]).map_err(|_|err)?;
        }
        "read" => {
            let mut query = tx
                .prepare("SELECT body FROM recordings ORDER BY id DESC LIMIT 10")
                .map_err(|_| err)?;
            let rows = query
                .query_map([], |row| row.get::<_, String>(0))
                .map_err(|_| err)?;
            for row in rows {
                output.push(serde_json::from_str(&row.map_err(|_| err)?).map_err(|_| err)?);
            }
        }
        "clear" => {
            tx.execute_batch("PRAGMA secure_delete=ON; DELETE FROM recordings;")
                .map_err(|_| err)?;
        }
        _ => return Err("未知记录操作"),
    }
    tx.commit().map_err(|_| err)?;
    Ok(output)
}
#[tauri::command]
pub async fn archive(
    app: tauri::AppHandle,
    mode: String,
    record: Option<Recording>,
) -> Result<Vec<Recording>, &'static str> {
    let dir = app
        .path()
        .app_local_data_dir()
        .map_err(|_| "记录目录不可用")?;
    tokio::task::spawn_blocking(move || {
        std::fs::create_dir_all(&dir).map_err(|_| "无法建立本地目录")?;
        let mut db = Connection::open(dir.join("vega.sqlite3")).map_err(|_| "无法打开本地记录")?;
        store(&mut db, &mode, record)
    })
    .await
    .map_err(|_| "记录任务失败")?
}
#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn retention_and_replay() {
        let mut db = Connection::open_in_memory().unwrap();
        for id in 0..12 {
            let r = Recording {
                id,
                simulated: true,
                stats: Value::Null,
                history: vec![serde_json::json!({"time":id,"speed":0,"shield":null})],
                incident: vec![],
                dropped: 0,
                log: vec![],
            };
            store(&mut db, "save", Some(r)).unwrap();
        }
        let all = store(&mut db, "read", None).unwrap();
        assert_eq!(all.len(), 10);
        assert_eq!(all[0].id, 11);
        assert_eq!(all[9].id, 2);
        assert_eq!(all[0].history[0]["speed"], 0);
        assert!(all[0].history[0]["shield"].is_null());
        store(&mut db, "clear", None).unwrap();
        assert!(store(&mut db, "read", None).unwrap().is_empty());
        db.execute_batch("PRAGMA user_version=2").unwrap();
        assert!(store(&mut db, "save", None).is_err());
    }
}
