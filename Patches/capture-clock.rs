// The app owns one paired phone session. A pause must park local reads
// without blocking input cleanup, cancellation or a later explicit resume.
mod capture_clock {
    use std::sync::LazyLock;
    use tokio::sync::{watch, Notify};
    use tokio::time::{Duration, Instant};

    #[derive(Clone, Copy)]
    pub(super) struct Policy {
        delay: u32,
        epoch: u64,
    }

    static POLICY: LazyLock<watch::Sender<Policy>> =
        LazyLock::new(|| watch::channel(Policy { delay: 65, epoch: 0 }).0);

    #[unsafe(no_mangle)]
    pub extern "C" fn skydive_capture_delay(ms: u32) {
        let delay = if ms == 0 { 0 } else { ms.clamp(20, 1200) };
        POLICY.send_if_modified(|p| {
            if delay == p.delay { return false; }
            if delay == 0 || p.delay == 0 { p.epoch = p.epoch.wrapping_add(1); }
            p.delay = delay;
            true
        });
    }

    pub(super) fn start() -> watch::Receiver<Policy> {
        skydive_capture_delay(65);
        POLICY.subscribe()
    }

    pub(super) fn epoch() -> u64 { POLICY.borrow().epoch }

    pub(super) async fn wait(policy: &mut watch::Receiver<Policy>, input: &Notify,
                             follow_up: &mut bool, first: bool) {
        let start = Instant::now();
        let mut immediate = first || std::mem::take(follow_up);
        loop {
            let delay = policy.borrow_and_update().delay;
            if delay == 0 {
                policy.changed().await.expect("permanent policy sender");
                immediate = true;
                continue;
            }
            if immediate { return; }
            tokio::select! {
                biased;
                result = policy.changed() => {
                    result.expect("permanent policy sender");
                    if policy.borrow().delay < delay { immediate = true; }
                }
                _ = input.notified() => { *follow_up = true; immediate = true; }
                _ = tokio::time::sleep_until(start + Duration::from_millis(delay.into())) => return,
            }
        }
    }

    #[cfg(test)]
    #[tokio::test(start_paused = true)]
    async fn suspend_resume_and_wake() {
        let mut policy = start();
        let input = Notify::new();
        let mut next = false;
        let t = Instant::now();
        skydive_capture_delay(740);
        wait(&mut policy, &input, &mut next, false).await;
        assert_eq!(t.elapsed(), Duration::from_millis(740));
        let before = epoch();
        skydive_capture_delay(0);
        input.notify_one();
        assert!(tokio::time::timeout(Duration::from_secs(10),
            wait(&mut policy, &input, &mut next, false)).await.is_err());
        skydive_capture_delay(65);
        assert_ne!(before, epoch());
        let t = Instant::now();
        wait(&mut policy, &input, &mut next, false).await;
        assert!(next);
        wait(&mut policy, &input, &mut next, false).await;
        assert_eq!(t.elapsed(), Duration::ZERO);
        skydive_capture_delay(800);
        tokio::join!(wait(&mut policy, &input, &mut next, false), async {
            tokio::time::sleep(Duration::from_millis(60)).await;
            skydive_capture_delay(65);
        });
        assert_eq!(t.elapsed(), Duration::from_millis(60));
    }
}
