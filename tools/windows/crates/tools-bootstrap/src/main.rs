use std::env;
use std::process::ExitCode;

const PRODUCT_NAME: &str = "Farframe Tools";
const CAPABILITY: &str = "windows-precision-touchpad";

fn main() -> ExitCode {
    let mut arguments = env::args().skip(1);
    match arguments.next().as_deref() {
        Some("--version" | "version") => {
            println!("{PRODUCT_NAME} {}", env!("CARGO_PKG_VERSION"));
            ExitCode::SUCCESS
        }
        Some("status") => {
            // The packaged executable is diagnostic-only until the Windows PTP
            // application and lifecycle gates pass.
            println!(
                "product={PRODUCT_NAME}\nversion={}\ncapability={CAPABILITY}\nstate=unavailable\nreason=ptp-route-unverified\ndiagnostic=farframe-tools-ptp.exe",
                env!("CARGO_PKG_VERSION")
            );
            ExitCode::SUCCESS
        }
        Some(_) => {
            eprintln!("usage: farframe-tools-bootstrap.exe [--version|status]");
            ExitCode::from(2)
        }
        None => {
            println!("{PRODUCT_NAME} is installed. The PTP route has not passed its product gate.");
            ExitCode::SUCCESS
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn product_identity_is_stable() {
        assert_eq!(PRODUCT_NAME, "Farframe Tools");
        assert_eq!(CAPABILITY, "windows-precision-touchpad");
    }
}
