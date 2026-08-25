use std::sync::atomic::{AtomicBool, Ordering};

pub(crate) const BASE_DPI: u32 = 96;

pub(crate) fn scale_for_dpi(value: i32, dpi: u32) -> i32 {
    let dpi = dpi.max(BASE_DPI);
    (((i64::from(value) * i64::from(dpi)) + i64::from(BASE_DPI / 2)) / i64::from(BASE_DPI)) as i32
}

pub(crate) fn logical_for_dpi(value: i32, dpi: u32) -> i32 {
    let dpi = dpi.max(BASE_DPI);
    (i64::from(value) * i64::from(BASE_DPI) / i64::from(dpi)) as i32
}

pub(crate) fn should_exit_after_rdp_disconnect(
    auto_exit_on_disconnect: bool,
    channel_was_ready: bool,
) -> bool {
    auto_exit_on_disconnect && channel_was_ready
}

#[derive(Clone, Copy, Debug, Eq, PartialEq)]
pub(crate) struct UiSnapshot {
    pub(crate) channel_connected: bool,
    pub(crate) touchpad_enabled: bool,
    pub(crate) touchpad_client_running: bool,
    pub(crate) auto_exit_on_disconnect: bool,
}

pub(crate) struct UiState {
    channel_connected: AtomicBool,
    touchpad_enabled: AtomicBool,
    touchpad_client_running: AtomicBool,
    auto_exit_on_disconnect: AtomicBool,
}

impl UiState {
    pub(crate) fn new() -> Self {
        Self {
            channel_connected: AtomicBool::new(false),
            touchpad_enabled: AtomicBool::new(true),
            touchpad_client_running: AtomicBool::new(false),
            auto_exit_on_disconnect: AtomicBool::new(false),
        }
    }

    pub(crate) fn snapshot(&self) -> UiSnapshot {
        UiSnapshot {
            channel_connected: self.channel_connected.load(Ordering::Acquire),
            touchpad_enabled: self.touchpad_enabled.load(Ordering::Acquire),
            touchpad_client_running: self.touchpad_client_running.load(Ordering::Acquire),
            auto_exit_on_disconnect: self.auto_exit_on_disconnect.load(Ordering::Acquire),
        }
    }

    pub(crate) fn set_channel_connected(&self, connected: bool) {
        self.channel_connected.store(connected, Ordering::Release);
    }

    pub(crate) fn set_touchpad_enabled(&self, enabled: bool) {
        self.touchpad_enabled.store(enabled, Ordering::Release);
    }

    pub(crate) fn set_touchpad_client_running(&self, running: bool) {
        self.touchpad_client_running
            .store(running, Ordering::Release);
    }

    pub(crate) fn set_auto_exit_on_disconnect(&self, enabled: bool) {
        self.auto_exit_on_disconnect
            .store(enabled, Ordering::Release);
    }
}

#[cfg(test)]
mod tests {
    use super::{
        UiSnapshot, UiState, logical_for_dpi, scale_for_dpi, should_exit_after_rdp_disconnect,
    };

    #[test]
    fn auto_exit_requires_both_setting_and_established_rdp_channel() {
        assert!(should_exit_after_rdp_disconnect(true, true));
        assert!(!should_exit_after_rdp_disconnect(false, true));
        assert!(!should_exit_after_rdp_disconnect(true, false));
        assert!(!should_exit_after_rdp_disconnect(false, false));
    }

    #[test]
    fn dpi_helpers_preserve_design_coordinates() {
        assert_eq!(scale_for_dpi(600, 96), 600);
        assert_eq!(scale_for_dpi(600, 144), 900);
        assert_eq!(scale_for_dpi(400, 192), 800);
        assert_eq!(logical_for_dpi(900, 144), 600);
        assert_eq!(logical_for_dpi(800, 192), 400);
    }

    #[test]
    fn defaults_to_waiting_with_touchpad_enabled() {
        let state = UiState::new();
        assert_eq!(
            state.snapshot(),
            UiSnapshot {
                channel_connected: false,
                touchpad_enabled: true,
                touchpad_client_running: false,
                auto_exit_on_disconnect: false,
            }
        );
    }

    #[test]
    fn publishes_channel_client_and_toggle_changes() {
        let state = UiState::new();
        state.set_channel_connected(true);
        state.set_touchpad_client_running(true);
        state.set_touchpad_enabled(false);
        state.set_auto_exit_on_disconnect(true);

        assert_eq!(
            state.snapshot(),
            UiSnapshot {
                channel_connected: true,
                touchpad_enabled: false,
                touchpad_client_running: true,
                auto_exit_on_disconnect: true,
            }
        );
    }
}
