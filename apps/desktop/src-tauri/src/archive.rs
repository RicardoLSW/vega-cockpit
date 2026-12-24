//! User-enabled local black box. One bounded tail per recording, no raw frames.
use crate::session::Snapshot;
use rusqlite::{params, Connection};
use serde::{Deserialize, Serialize};
use serde_json::{json, Value};
use sha2::{Digest, Sha256};
use std::path::{Path, PathBuf};
use tauri::Manager;

#[derive(Serialize, Deserialize)]
pub struct Recording {
    pub id: i64,
    pub simulated: bool,
    pub stats: Value,
    pub history: Vec<Value>,
    #[serde(default)]
    pub incident: Vec<Value>,
    #[serde(default)]
    pub dropped: usize,
    pub log: Vec<Value>,
}
/// Only this closed set is accepted by the private pipe and the V3 history route.
#[derive(Deserialize)]
#[serde(tag = "mode", rename_all = "snake_case", deny_unknown_fields)]
pub(crate) enum Query {
    Request,
    Index,
    Current,
    Open {
        id: i64,
    },
    Start,
    Stop,
    Trim {
        keep: u8,
        confirmed: bool,
        revision: String,
    },
}
impl Query {
    pub fn writes(&self) -> bool {
        matches!(self, Self::Start | Self::Stop | Self::Trim { .. })
    }
}

const IO_ERROR: &str = "本地记录读写失败";
fn transaction(db: &mut Connection) -> Result<rusqlite::Transaction<'_>, &'static str> {
    let tx = db.transaction().map_err(|_| IO_ERROR)?;
    match tx.pragma_query_value(None,"user_version",|r|r.get::<_,i32>(0)).map_err(|_|IO_ERROR)? {
        0 => tx.execute_batch("CREATE TABLE recordings(id INTEGER PRIMARY KEY, body TEXT NOT NULL); PRAGMA user_version=1;").map_err(|_|IO_ERROR)?,
        1 => (),
        _ => return Err("不兼容的黑匣子版本"),
    }
    Ok(tx)
}

fn connect(dir: &Path) -> Result<Connection, &'static str> {
    std::fs::create_dir_all(dir).map_err(|_| "无法建立本地目录")?;
    let db = Connection::open(dir.join("vega.sqlite3")).map_err(|_| "无法打开本地记录")?;
    db.busy_timeout(std::time::Duration::from_millis(400))
        .map_err(|_| IO_ERROR)?;
    Ok(db)
}

pub struct Catalog {
    pub ids: Vec<i64>,
    pub total: usize,
    pub truncated: bool,
    pub revision: String,
}

impl Catalog {
    // One definition of visibility for both the picker and the delete plan.
    // Bind consent to membership and recording state, not changing samples.
    fn read(db: &Connection, recording: bool) -> Result<Self, &'static str> {
        let mut query = db
            .prepare(
                "SELECT id, CASE WHEN length(CAST(body AS BLOB)) <= 131072 AND json_valid(body)
             THEN json_type(body,'$.simulated')='false' AND json_extract(body,'$.id')=id
                  AND json_type(body,'$.history')='array' AND json_type(body,'$.log')='array'
             ELSE 0 END FROM recordings ORDER BY id DESC",
            )
            .map_err(|_| IO_ERROR)?;
        let mut rows = query.query([]).map_err(|_| IO_ERROR)?;
        let mut ids = Vec::new();
        let mut total = 0;
        let mut truncated = false;
        let mut digest = Sha256::new();
        digest.update([recording as u8]);
        while let Some(row) = rows.next().map_err(|_| IO_ERROR)? {
            let id: i64 = row.get(0).map_err(|_| IO_ERROR)?;
            let visible = row.get::<_, Option<bool>>(1).map_err(|_| IO_ERROR)? == Some(true);
            total += 1;
            digest.update(id.to_be_bytes());
            digest.update([visible as u8]);
            if visible {
                if ids.len() < 10 {
                    ids.push(id);
                } else {
                    truncated = true;
                }
            }
        }
        Ok(Self {
            ids,
            total,
            truncated,
            revision: format!("{:x}", digest.finalize()),
        })
    }
    pub fn validate(&self, keep: u8, expected: &str) -> WriteResult {
        if self.revision != expected {
            return Err("存档目录或记录状态已变化，请刷新后重新确认");
        }
        match keep {
            0 if self.total > 0 => Ok(()),
            3 if self.truncated => Err("目录超出显示上限，已禁止部分清理"),
            3 if self.ids.len() > 3 => Ok(()),
            _ => Err("没有符合此范围的待删航程"),
        }
    }
}

pub fn index(dir: &Path, recording: bool) -> Result<Catalog, &'static str> {
    let mut db = connect(dir)?;
    let tx = transaction(&mut db)?;
    let catalog = Catalog::read(&tx, recording)?;
    tx.commit().map_err(|_| IO_ERROR)?;
    Ok(catalog)
}

pub fn open(dir: &Path, id: i64) -> Result<Recording, &'static str> {
    let mut db = connect(dir)?;
    let tx = transaction(&mut db)?;
    let body: String = tx
        .query_row(
            "SELECT body FROM recordings WHERE id=?1 AND length(CAST(body AS BLOB))<=131072",
            [id],
            |r| r.get(0),
        )
        .map_err(|error| match error {
            rusqlite::Error::QueryReturnedNoRows => "该记录已移除或不可用，请刷新存档",
            _ => IO_ERROR,
        })?;
    let data: Recording = serde_json::from_str(&body).map_err(|_| IO_ERROR)?;
    if data.id != id || data.simulated {
        return Err("该记录不可用");
    }
    Ok(data)
}

// The legacy v1 JSON columns are extensible. Never copy them wholesale to a
// peripheral, even for previously trusted files or newly added SDK fields.
impl Recording {
    pub fn project(self, remote: bool) -> Value {
        fn numbers(row: &Value, keys: &str) -> Value {
            let mut out = json!({});
            for key in keys.split_ascii_whitespace() {
                if row[key].is_number() {
                    out[key] = row[key].clone();
                }
            }
            out
        }
        fn point(row: &Value) -> Value {
            let mut out = numbers(
                row,
                "time speed radar vertical gear altitude shield hull g heart",
            );
            for key in ["break", "landed"] {
                out[key] = json!(row[key].as_bool());
            }
            out["alarms"] = row["alarms"]
                .as_array()
                .into_iter()
                .flatten()
                .filter_map(Value::as_str)
                .take(24)
                .map(Value::from)
                .collect();
            out["faces"] = row["faces"]
                .as_array()
                .into_iter()
                .flatten()
                .take(4)
                .map(|f| json!({"name":f["name"].as_str(),"value":f["value"].as_f64()}))
                .collect();
            out
        }
        let mut stats = numbers(
            &self.stats,
            "online flight distance maxSpeed peak hydrogen quantum missiles decoy noise",
        );
        if !remote {
            stats["uec"] = json!(self.stats["uec"].as_str());
        }
        stats["legs"] = self.stats["legs"]
            .as_array()
            .into_iter()
            .flatten()
            .take(20)
            .map(|v| numbers(v, "time seconds"))
            .collect();
        let log: Vec<_> = self
            .log
            .iter()
            .take(100)
            .filter_map(|row| {
                let kind = row["kind"].as_str()?;
                if remote && !matches!(kind, "角色" | "连接" | "系统" | "防御" | "着陆" | "告警")
                {
                    return None;
                }
                Some(
                    json!({"time":row["time"].as_i64(), "kind":kind, "text":row["text"].as_str()?}),
                )
            })
            .collect();
        json!({"id": self.id, "history": self.history.iter().take(61).map(point).collect::<Vec<_>>(),
            "incident": self.incident.iter().take(72).map(point).collect::<Vec<_>>(),
            "stats":stats, "log":log, "dropped":self.dropped})
    }
}

fn store(
    db: &mut Connection,
    mode: &str,
    record: Option<Recording>,
) -> Result<Vec<Recording>, &'static str> {
    let err = IO_ERROR;
    let tx = transaction(db)?;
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
        _ => return Err("未知记录操作"),
    }
    tx.commit().map_err(|_| err)?;
    Ok(output)
}
// Do the potentially slow delete in a private transaction. Revocation during
// that work rolls it back; hold the permission guard only through commit.
pub fn trim<G>(
    dir: &Path,
    keep: u8,
    expected: &str,
    was_recording: bool,
    authorize: impl FnOnce() -> Option<G>,
) -> WriteResult {
    let mut db = connect(dir)?;
    let tx = transaction(&mut db)?;
    let catalog = Catalog::read(&tx, was_recording)?;
    catalog.validate(keep, expected)?;
    tx.pragma_update(None, "secure_delete", true)
        .map_err(|_| IO_ERROR)?;
    if keep == 0 {
        // Only the explicitly labelled full purge includes hidden legacy rows.
        tx.execute("DELETE FROM recordings", [])
            .map_err(|_| IO_ERROR)?;
    } else {
        for id in &catalog.ids[3..] {
            tx.execute("DELETE FROM recordings WHERE id=?1", [id])
                .map_err(|_| IO_ERROR)?;
        }
    }
    let _permit = authorize().ok_or("历史授权变更，已停止记录，未清理存档")?;
    tx.commit().map_err(|_| IO_ERROR)
}

pub fn now_ms() -> i64 {
    std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)
        .unwrap_or_default()
        .as_millis() as i64
}

pub fn access(
    dir: &Path,
    mode: &str,
    record: Option<Recording>,
) -> Result<Vec<Recording>, &'static str> {
    let mut db = connect(dir)?;
    store(&mut db, mode, record)
}

// Every queued item replaces the complete bounded tail, never an incremental event.
// Opening the DB, allocating an id and the first commit all happen off the pump.
// Segment boundaries are ordered with ordinary samples, never coalesced away.
type WriteResult = Result<(), &'static str>;
pub type Ready = std::sync::mpsc::Receiver<WriteResult>;
pub struct Writer {
    segment: i64,
    tx: std::sync::mpsc::SyncSender<Recording>,
    thread: std::thread::JoinHandle<WriteResult>,
}
impl Writer {
    pub fn start(dir: PathBuf, snapshot: &Snapshot) -> Result<(Self, Ready), &'static str> {
        let first = snapshot.recording(now_ms());
        let segment = first.id;
        let (tx, rx) = std::sync::mpsc::sync_channel::<Recording>(2);
        let (ack, ready) = std::sync::mpsc::channel();
        let thread = std::thread::Builder::new()
            .name("vega-archive".into())
            .spawn(move || {
                let mut db = connect(&dir)?;
                let tx = transaction(&mut db)?;
                let mut last: i64 = tx
                    .query_row("SELECT coalesce(max(id),0) FROM recordings", [], |r| {
                        r.get(0)
                    })
                    .map_err(|_| IO_ERROR)?;
                tx.commit().map_err(|_| IO_ERROR)?;
                let mut current = None;
                let mut ack = Some(ack);
                for mut record in std::iter::once(first).chain(rx) {
                    if current != Some(record.id) {
                        current = Some(record.id);
                        last = record.id.max(last.checked_add(1).ok_or(IO_ERROR)?);
                    }
                    record.id = last;
                    let result = store(&mut db, "save", Some(record)).map(|_| ());
                    if let Some(sender) = ack.take() {
                        let _ = sender.send(result);
                    }
                    result?;
                }
                Ok(())
            })
            .map_err(|_| "记录任务启动失败")?;
        Ok((
            Self {
                segment,
                tx,
                thread,
            },
            ready,
        ))
    }
    pub fn rotate(&mut self, snapshot: &Snapshot) -> WriteResult {
        // Preserve the old tail even if the first reconnect batch subsumes the stale notification.
        self.tx
            .send(snapshot.recording(self.segment))
            .map_err(|_| IO_ERROR)?;
        self.segment = now_ms().max(self.segment.saturating_add(1));
        Ok(())
    }
    pub fn final_sample(&self, snapshot: &Snapshot) -> Recording {
        snapshot.recording(self.segment)
    }
    pub fn checkpoint(&self, snapshot: &Snapshot, sample: bool) -> Result<(), &'static str> {
        use std::sync::mpsc::TrySendError;
        if self.thread.is_finished() {
            return Err("本地记录写入失败，已停止记录");
        }
        if sample
            && matches!(
                self.tx.try_send(snapshot.recording(self.segment)),
                Err(TrySendError::Disconnected(_))
            )
        {
            return Err("本地记录写入失败，已停止记录");
        }
        Ok(())
    }
    pub fn finish(self, last: Recording) -> WriteResult {
        let sent = self.tx.send(last);
        drop(self.tx);
        self.thread.join().map_err(|_| "记录任务失败")??;
        sent.map_err(|_| "本地记录写入失败")
    }
}

#[tauri::command]
pub async fn archive(
    app: tauri::AppHandle,
    host: tauri::State<'_, std::sync::Arc<crate::host::Host>>,
    mode: String,
) -> Result<Vec<Recording>, &'static str> {
    let dir = app
        .path()
        .app_local_data_dir()
        .map_err(|_| "记录目录不可用")?;
    let host = host.inner().clone();
    tokio::task::spawn_blocking(move || {
        match mode.as_str() {
            "read" => return access(&dir, "read", None),
            "clear" => host.clear()?,
            "start" => host.record(true)?,
            "stop" => host.record(false)?,
            _ => return Err("未知记录操作"),
        }
        Ok(vec![])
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
        db.execute_batch("PRAGMA user_version=2").unwrap();
        assert!(store(&mut db, "save", None).is_err());
    }
    #[test]
    fn retain_three_counts_visible_flights_not_hidden_rows() {
        // Chronological, oldest first. S = hidden v1 simulated flight.
        for (layout, expected) in [
            ("VVVSSS", vec![3, 2, 1]),
            ("VVVSV", vec![5, 3, 2]),
            ("SVVVV", vec![5, 4, 3]),
            ("VVVVSSS", vec![4, 3, 2]),
            ("SSS", vec![]),
            ("VSS", vec![1]),
            ("VVS", vec![2, 1]),
        ] {
            let dir = std::env::temp_dir().join(uuid::Uuid::new_v4().to_string());
            for (i, kind) in layout.chars().enumerate() {
                let data = Recording {
                    id: i as i64 + 1,
                    simulated: kind == 'S',
                    stats: Value::Null,
                    history: vec![],
                    incident: vec![],
                    log: vec![],
                    dropped: 0,
                };
                access(&dir, "save", Some(data)).unwrap();
            }
            let before = index(&dir, false).unwrap();
            let result = trim(&dir, 3, &before.revision, false, || Some(()));
            let after = index(&dir, false).unwrap().ids;
            let stored = access(&dir, "read", None).unwrap();
            std::fs::remove_dir_all(dir).unwrap();
            assert_eq!(after, expected, "{layout}");
            assert_eq!(result.is_ok(), before.ids.len() > 3, "{layout}");
            assert_eq!(
                stored.iter().filter(|r| r.simulated).count(),
                layout.matches('S').count()
            );
        }
    }
    #[test]
    fn no_partial_cleanup_of_an_oversized_legacy_directory() {
        let dir = std::env::temp_dir().join(uuid::Uuid::new_v4().to_string());
        let db = connect(&dir).unwrap();
        db.execute_batch("CREATE TABLE recordings(id INTEGER PRIMARY KEY, body TEXT NOT NULL); PRAGMA user_version=1;").unwrap();
        for id in 1..=11 {
            let body = json!({"id":id,"simulated":false,"history":[],"log":[],"stats":{}});
            db.execute(
                "INSERT INTO recordings VALUES(?1,?2)",
                params![id, body.to_string()],
            )
            .unwrap();
        }
        let before = index(&dir, false).unwrap();
        let result = trim(&dir, 3, &before.revision, false, || Some(()));
        let after = index(&dir, false).unwrap();
        drop(db);
        std::fs::remove_dir_all(dir).unwrap();
        assert!(result.is_err());
        assert_eq!(before.total, after.total);
    }
    #[test]
    fn v1_read_is_idempotent_and_only_one_filtered_record_leaves_host() {
        let dir = std::env::temp_dir().join(uuid::Uuid::new_v4().to_string());
        let db = connect(&dir).unwrap();
        db.execute_batch("CREATE TABLE recordings(id INTEGER PRIMARY KEY, body TEXT NOT NULL); PRAGMA user_version=1;").unwrap();
        for id in 1..=5 {
            let body=json!({"id":id,"simulated":id==1,
                "history":[{"time":1000,"speed":0,"shield":null,"extra":"private", "faces":[{"name":"前","value":0,"id":"private"}],"alarms":["舰体受击"]}],
                "stats":{"uec":"9007199254740993","distance":500,"legs":[{"time":1000,"seconds":0,"extra":"private"}]},
                "log":[{"time":1000,"kind":"角色","text":"角色重生","name":"private"},{"kind":"操控","text":"private"}]}).to_string();
            db.execute("INSERT INTO recordings VALUES(?1,?2)", params![id, body])
                .unwrap();
        }
        let raw = || {
            db.query_row("SELECT body FROM recordings WHERE id=5", [], |r| {
                r.get::<_, String>(0)
            })
            .unwrap()
        };
        let original = raw();
        db.execute(
            "INSERT INTO recordings VALUES(-1, 'damaged synthetic row')",
            [],
        )
        .unwrap();
        for _ in 0..2 {
            assert_eq!(index(&dir, false).unwrap().ids, [5, 4, 3, 2]);
            assert!(open(&dir, 1).is_err());
            let view = open(&dir, 5).unwrap().project(true);
            assert_eq!(view["history"][0]["speed"], 0);
            assert!(view["history"][0]["shield"].is_null());
            assert_eq!(view["log"][0]["text"], "角色重生");
            assert_eq!(view["incident"], json!([]));
            assert!(!view.to_string().contains("private"));
            assert_eq!(view["stats"], json!({"uec":"9007199254740993"}));
            assert_eq!(
                open(&dir, 5).unwrap().project(false)["stats"]["uec"],
                "9007199254740993"
            );
        }
        assert_eq!(raw(), original);
        let catalog = index(&dir, false).unwrap();
        assert_eq!(catalog.total, 6);
        assert!(trim(&dir, 0, &catalog.revision, false, || None::<()>).is_err());
        assert!(trim(&dir, 0, &catalog.revision, true, || Some(())).is_err());
        // Same count, different membership: neither stale scope may apply.
        db.execute("UPDATE recordings SET id=-2 WHERE id=-1", [])
            .unwrap();
        for keep in [0, 3] {
            assert!(trim(&dir, keep, &catalog.revision, false, || Some(())).is_err());
        }
        let catalog = index(&dir, false).unwrap();
        assert_eq!(index(&dir, false).unwrap().ids, [5, 4, 3, 2]);
        trim(&dir, 3, &catalog.revision, false, || Some(())).unwrap();
        assert_eq!(index(&dir, false).unwrap().ids, [5, 4, 3]);
        db.execute_batch("PRAGMA user_version=2").unwrap();
        assert!(trim(&dir, 0, &catalog.revision, false, || Some(())).is_err());
        assert!(index(&dir, false).is_err());
        assert_eq!(raw(), original);
        drop(db);
        std::fs::remove_dir_all(dir).unwrap();
    }
}
