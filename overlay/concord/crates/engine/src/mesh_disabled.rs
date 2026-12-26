//! Minimal mesh API used by the engine when the Tailscale feature is not linked.
//! Android builds use this module so ordinary proxy operation remains available without tsnet.

use std::io;
use std::net::IpAddr;
use std::sync::Arc;

use async_trait::async_trait;
use concord_common::mesh::{InboundPorts, MeshControl, MeshPing, MeshStatus};
use concord_common::{FlowHandler, Tasks};
use concord_platform::Platform;
use tokio::sync::watch;

pub const SUFFIXES_FILE: &str = "suffixes.json";

#[derive(Clone, Debug, Default)]
pub struct TailscaleSpec;

pub struct StagedToken;

pub struct Inbound {
    pub ports: InboundPorts,
    pub handler: Arc<dyn FlowHandler>,
}

pub enum ReconcileGoal {
    Clear,
    ConfigureStopped(TailscaleSpec),
    EnsureRunning(TailscaleSpec),
    StartCurrent,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Committed {
    Applied,
    AppliedWithFault(&'static str),
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum ReconcileOutcome {
    Applied,
    AppliedWithFault(&'static str),
    StaleCandidate,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Stale;

pub struct MeshPlan;

impl MeshPlan {
    pub fn with_inbound(self, _inbound: Inbound) -> Self {
        self
    }

    pub fn apply(self) -> Committed {
        Committed::Applied
    }
}

pub struct Mesh {
    changes: watch::Sender<u64>,
}

impl Mesh {
    pub fn new(_platform: Arc<dyn Platform>, _tasks: Tasks) -> Arc<Self> {
        let (changes, _) = watch::channel(0);
        Arc::new(Self { changes })
    }

    pub async fn prepare(self: &Arc<Self>, _goal: ReconcileGoal) -> Result<MeshPlan, Stale> {
        Ok(MeshPlan)
    }

    pub async fn reconcile(self: &Arc<Self>, _goal: ReconcileGoal) -> ReconcileOutcome {
        ReconcileOutcome::Applied
    }

    pub fn error(&self) -> Option<String> {
        None
    }

    pub fn halt(&self) {}

    pub async fn drained(&self) {}
}

#[async_trait]
impl MeshControl for Mesh {
    async fn status(&self) -> MeshStatus {
        MeshStatus {
            state: concord_common::mesh::MeshState::Stopped,
            ..Default::default()
        }
    }

    fn changes(&self) -> watch::Receiver<u64> {
        self.changes.subscribe()
    }

    async fn set_exit_node(&self, _exit_node: &str) -> io::Result<()> {
        Err(unavailable())
    }

    async fn logout(&self) -> io::Result<()> {
        Err(unavailable())
    }

    async fn ping(&self, _peer: IpAddr, _deadline: tokio::time::Instant) -> io::Result<MeshPing> {
        Err(unavailable())
    }
}

pub fn tailscale_runtime_bytes() -> Option<u64> {
    None
}

fn unavailable() -> io::Error {
    io::Error::new(
        io::ErrorKind::Unsupported,
        "Tailscale is not included in this build",
    )
}
