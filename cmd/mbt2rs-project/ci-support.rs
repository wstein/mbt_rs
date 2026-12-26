// Imported process adapters for the generated Rust. Only the worker touches
// the Child. The reader runs separately so a full pipe cannot block the
// timeout or prevent cancellation from dropping a child.
use Json::{Fields as Object, Null};
use std::{
    future::Future,
    io::{self, Read},
    pin::Pin,
    process::{Command, Stdio},
    sync::{Arc, Mutex, mpsc},
    task::{Context, Poll, Wake, Waker},
    time::{Duration, Instant},
};

struct ProcessState {
    result: Option<io::Result<Vec<u8>>>,
    wake: Option<Waker>,
    cancelled: bool,
}
struct Output(Arc<Mutex<ProcessState>>);
impl Future for Output {
    type Output = io::Result<Vec<u8>>;
    fn poll(self: Pin<&mut Self>, cx: &mut Context<'_>) -> Poll<Self::Output> {
        let mut state = self.0.lock().unwrap();
        if let Some(result) = state.result.take() {
            return Poll::Ready(result);
        }
        state.wake = Some(cx.waker().clone());
        Poll::Pending
    }
}
impl Drop for Output {
    fn drop(&mut self) {
        self.0.lock().unwrap().cancelled = true;
    }
}

fn collect(mut cmd: Command, timeout: Duration, cap: usize, accept_one: bool) -> Output {
    let state = Arc::new(Mutex::new(ProcessState {
        result: None,
        wake: None,
        cancelled: false,
    }));
    let handle = Output(state.clone());
    std::thread::spawn(move || {
        let mut run = || -> io::Result<Vec<u8>> {
            let start = Instant::now();
            let mut child = cmd
                .stdin(Stdio::null())
                .stdout(Stdio::piped())
                .stderr(Stdio::null())
                .spawn()?;
            let stdout = child.stdout.take().unwrap();
            let (send, receive) = mpsc::channel();
            std::thread::spawn(move || {
                let mut bytes = vec![];
                let result = stdout
                    .take((cap + 1) as u64)
                    .read_to_end(&mut bytes)
                    .map(|_| bytes);
                let _ = send.send(result);
            });
            let mut bytes = None;
            let result = (|| {
                loop {
                    if state.lock().unwrap().cancelled {
                        return Err(io::ErrorKind::Interrupted.into());
                    }
                    if start.elapsed() >= timeout {
                        return Err(io::ErrorKind::TimedOut.into());
                    }
                    if bytes.is_none() {
                        match receive.recv_timeout(Duration::from_millis(5)) {
                            Ok(data) => {
                                let data = data?;
                                if data.len() > cap {
                                    return Err(io::Error::other("process output limit"));
                                }
                                bytes = Some(data);
                            }
                            Err(mpsc::RecvTimeoutError::Disconnected) => {
                                return Err(io::ErrorKind::BrokenPipe.into());
                            }
                            Err(mpsc::RecvTimeoutError::Timeout) => continue,
                        }
                    }
                    if let Some(status) = child.try_wait()? {
                        if status.success() || (accept_one && status.code() == Some(1)) {
                            return Ok(bytes.take().unwrap());
                        }
                        return Err(io::Error::other(status.to_string()));
                    }
                    std::thread::sleep(Duration::from_millis(5));
                }
            })();
            if result.is_err() {
                let _ = child.kill();
                let _ = child.wait();
            }
            result
        };
        let result = run();
        let wake = {
            let mut shared = state.lock().unwrap();
            shared.result = Some(result);
            shared.wake.take()
        };
        if let Some(waker) = wake {
            waker.wake();
        }
    });
    handle
}

fn child_command(tool: &str) -> Command {
    let mut command = Command::new(tool);
    command.env_clear();
    for (name, value) in std::env::vars_os() {
        if !name.to_string_lossy().starts_with("GIT_") {
            command.env(name, value);
        }
    }
    command
        .env("GIT_TERMINAL_PROMPT", "0")
        .env("GIT_OPTIONAL_LOCKS", "0");
    command
}
async fn read_git(
    repo: String,
    args: Vec<String>,
    allow_missing: Option<bool>,
) -> io::Result<String> {
    let mut cmd = child_command("git");
    cmd.env("GIT_NO_LAZY_FETCH", "1")
        .env("GIT_NO_REPLACE_OBJECTS", "1")
        .env("GIT_ALLOW_PROTOCOL", "")
        .env("LC_ALL", "C")
        .args([
            "--no-pager",
            "-c",
            "core.fsmonitor=false",
            "-c",
            "diff.orderFile=/dev/null",
            "-C",
            &repo,
        ])
        .args(args);
    let bytes = collect(
        cmd,
        Duration::from_secs(15),
        8 * 1024 * 1024,
        allow_missing.unwrap_or(false),
    )
    .await?;
    Ok(String::from_utf8_lossy(&bytes).into_owned())
}
async fn run_stw(repo: String, tool: String, args: Vec<String>, millis: i32) -> io::Result<Json> {
    let mut cmd = child_command(&tool);
    cmd.current_dir(repo).args(args);
    let bytes = collect(
        cmd,
        Duration::from_millis(millis.try_into().map_err(io::Error::other)?),
        2 * 1024 * 1024,
        true,
    )
    .await?;
    let value = serde_json::from_str(&String::from_utf8_lossy(&bytes))?;
    Ok(import_json(value))
}
fn import_json(value: serde_json::Value) -> Json {
    use serde_json::Value;
    match value {
        Value::Null => Json::Null,
        Value::Bool(v) => Json::Bool(v),
        Value::String(v) => Json::Text(v),
        Value::Number(v) => Json::Float(v.as_f64().unwrap()),
        Value::Array(values) => Json::array(values.into_iter().map(import_json)),
        Value::Object(values) => Json::Fields(
            values
                .into_iter()
                .map(|(key, value)| (key, import_json(value)))
                .collect(),
        ),
    }
}
struct WakeThread(std::thread::Thread);
impl Wake for WakeThread {
    fn wake(self: Arc<Self>) {
        self.0.unpark();
    }
}
fn run<F: Future>(future: F) -> F::Output {
    let mut future = std::pin::pin!(future);
    let waker = Waker::from(Arc::new(WakeThread(std::thread::current())));
    let mut context = Context::from_waker(&waker);
    loop {
        if let Poll::Ready(output) = future.as_mut().poll(&mut context) {
            return output;
        }
        std::thread::park_timeout(Duration::from_secs(1));
    }
}
