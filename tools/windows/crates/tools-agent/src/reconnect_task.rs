use std::env;
use std::ffi::{OsStr, OsString};
use std::fs::{self, OpenOptions};
use std::io::Write;
use std::os::windows::process::CommandExt;
use std::path::{Path, PathBuf};
use std::process::{Command, Output};
use std::thread;
use std::time::Duration;
use std::time::{SystemTime, UNIX_EPOCH};

use windows_sys::Win32::Security::Authentication::Identity::{GetUserNameExW, NameSamCompatible};

const CREATE_NO_WINDOW: u32 = 0x0800_0000;
const TASK_NAME: &str = "Farframe Tools RDP Reconnect";
const EVENT_CHANNEL: &str = "Microsoft-Windows-TerminalServices-LocalSessionManager/Operational";
const EVENT_QUERY: &str = "*[System/EventID=25]";

struct TaskXmlFile(PathBuf);

impl Drop for TaskXmlFile {
    fn drop(&mut self) {
        let _ = fs::remove_file(&self.0);
    }
}

pub(crate) fn register() -> Result<(), String> {
    let executable = env::current_exe().map_err(|_| "reconnect-task-path-unavailable")?;
    let user = current_user()?;
    let xml = write_task_xml(&executable, &user)?;
    let output = run_schtasks([
        OsString::from("/Create"),
        OsString::from("/TN"),
        OsString::from(TASK_NAME),
        OsString::from("/XML"),
        xml.0.as_os_str().to_owned(),
        OsString::from("/F"),
    ])?;
    if output.status.success() {
        Ok(())
    } else {
        Err(format!(
            "reconnect-task-create-error-{}",
            output.status.code().unwrap_or(-1)
        ))
    }
}

pub(crate) fn unregister() -> Result<(), String> {
    let query = run_schtasks([
        OsString::from("/Query"),
        OsString::from("/TN"),
        OsString::from(TASK_NAME),
    ])?;
    if !query.status.success() {
        return Ok(());
    }
    let output = run_schtasks([
        OsString::from("/Delete"),
        OsString::from("/TN"),
        OsString::from(TASK_NAME),
        OsString::from("/F"),
    ])?;
    if !output.status.success() {
        return Err(format!(
            "reconnect-task-delete-error-{}",
            output.status.code().unwrap_or(-1)
        ));
    }
    // Task Scheduler can briefly continue returning the deleted task while a
    // just-finished action is being finalized. Wait for the task to disappear
    // so MSI removal does not race that bookkeeping.
    for _ in 0..40 {
        let query = run_schtasks([
            OsString::from("/Query"),
            OsString::from("/TN"),
            OsString::from(TASK_NAME),
        ])?;
        if !query.status.success() {
            return Ok(());
        }
        thread::sleep(Duration::from_millis(50));
    }
    Err("reconnect-task-delete-timeout".to_owned())
}

fn write_task_xml(executable: &Path, user: &str) -> Result<TaskXmlFile, String> {
    let nonce = SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map_err(|_| "reconnect-task-clock-error")?
        .as_nanos();
    let path = env::temp_dir().join(format!(
        "farframe-tools-reconnect-{}-{nonce}.xml",
        std::process::id()
    ));
    let mut file = OpenOptions::new()
        .write(true)
        .create_new(true)
        .open(&path)
        .map_err(|error| {
            format!(
                "reconnect-task-xml-create-error-{}",
                error.raw_os_error().unwrap_or(0)
            )
        })?;
    let xml = task_xml(executable, user);
    let mut encoded = Vec::with_capacity((xml.len() + 1) * 2);
    encoded.extend_from_slice(&[0xff, 0xfe]);
    for code_unit in xml.encode_utf16() {
        encoded.extend_from_slice(&code_unit.to_le_bytes());
    }
    file.write_all(&encoded).map_err(|error| {
        format!(
            "reconnect-task-xml-write-error-{}",
            error.raw_os_error().unwrap_or(0)
        )
    })?;
    Ok(TaskXmlFile(path))
}

fn task_xml(executable: &Path, user: &str) -> String {
    let command = xml_escape(&executable.to_string_lossy());
    let user = xml_escape(user);
    let channel = xml_escape(EVENT_CHANNEL);
    let query = xml_escape(EVENT_QUERY);
    format!(
        r#"<?xml version="1.0" encoding="UTF-16"?>
<Task version="1.2" xmlns="http://schemas.microsoft.com/windows/2004/02/mit/task">
  <RegistrationInfo><Description>Starts Farframe Tools after an RDP session reconnects.</Description></RegistrationInfo>
  <Triggers>
    <EventTrigger>
      <Enabled>true</Enabled>
      <Subscription>&lt;QueryList&gt;&lt;Query Id="0" Path="{channel}"&gt;&lt;Select Path="{channel}"&gt;{query}&lt;/Select&gt;&lt;/Query&gt;&lt;/QueryList&gt;</Subscription>
      <Delay>PT2S</Delay>
    </EventTrigger>
  </Triggers>
  <Principals>
    <Principal id="Author"><UserId>{user}</UserId><LogonType>InteractiveToken</LogonType><RunLevel>LeastPrivilege</RunLevel></Principal>
  </Principals>
  <Settings>
    <MultipleInstancesPolicy>IgnoreNew</MultipleInstancesPolicy>
    <DisallowStartIfOnBatteries>false</DisallowStartIfOnBatteries>
    <StopIfGoingOnBatteries>false</StopIfGoingOnBatteries>
    <AllowHardTerminate>true</AllowHardTerminate>
    <StartWhenAvailable>true</StartWhenAvailable>
    <AllowStartOnDemand>true</AllowStartOnDemand>
    <Enabled>true</Enabled>
    <Hidden>false</Hidden>
    <RunOnlyIfIdle>false</RunOnlyIfIdle>
    <WakeToRun>false</WakeToRun>
    <ExecutionTimeLimit>PT0S</ExecutionTimeLimit>
    <Priority>7</Priority>
  </Settings>
  <Actions Context="Author"><Exec><Command>{command}</Command><Arguments>ensure-running</Arguments></Exec></Actions>
</Task>"#
    )
}

fn xml_escape(value: &str) -> String {
    value
        .replace('&', "&amp;")
        .replace('<', "&lt;")
        .replace('>', "&gt;")
        .replace('"', "&quot;")
        .replace('\'', "&apos;")
}

fn current_user() -> Result<String, String> {
    let mut buffer = [0_u16; 512];
    let mut length = buffer.len() as u32;
    if !unsafe { GetUserNameExW(NameSamCompatible, buffer.as_mut_ptr(), &mut length) } {
        return Err(format!(
            "reconnect-task-user-error-{}",
            std::io::Error::last_os_error().raw_os_error().unwrap_or(0)
        ));
    }
    let length = usize::try_from(length).map_err(|_| "reconnect-task-user-invalid")?;
    let username = String::from_utf16(&buffer[..length])
        .map_err(|_| "reconnect-task-user-invalid")?
        .trim_end_matches('\0')
        .to_owned();
    if username.is_empty() {
        Err("reconnect-task-user-unavailable".to_owned())
    } else {
        Ok(username)
    }
}

fn run_schtasks<I, S>(arguments: I) -> Result<Output, String>
where
    I: IntoIterator<Item = S>,
    S: AsRef<OsStr>,
{
    Command::new("schtasks.exe")
        .args(arguments)
        .creation_flags(CREATE_NO_WINDOW)
        .output()
        .map_err(|error| {
            format!(
                "reconnect-task-command-error-{}",
                error.raw_os_error().unwrap_or(0)
            )
        })
}

#[cfg(test)]
mod tests {
    use std::path::Path;

    use super::{EVENT_CHANNEL, EVENT_QUERY, task_xml, xml_escape};

    #[test]
    fn reconnect_task_targets_rdp_event_and_idempotent_agent_command() {
        let xml = task_xml(
            Path::new(r"C:\Program Files\Farframe\farframe-tools-agent.exe"),
            r"TEST\Farframe&User",
        );

        assert!(xml.contains(EVENT_CHANNEL));
        assert!(xml.contains(EVENT_QUERY));
        assert!(xml.contains("<Delay>PT2S</Delay>"));
        assert!(xml.contains("<LogonType>InteractiveToken</LogonType>"));
        assert!(xml.contains("<ExecutionTimeLimit>PT0S</ExecutionTimeLimit>"));
        assert!(
            xml.contains(r"<Command>C:\Program Files\Farframe\farframe-tools-agent.exe</Command>")
        );
        assert!(xml.contains("<Arguments>ensure-running</Arguments>"));
        assert!(xml.contains(r"TEST\Farframe&amp;User"));
        assert_eq!(xml_escape("<&>\"'"), "&lt;&amp;&gt;&quot;&apos;");
    }
}
