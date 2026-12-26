use std::io::{self, Read};

use concord_common::Origin;
use concord_api::{Control, ControlOptions, ControlService, EventBus};
use concord_engine::{Engine, EngineConfig, HostProfile};
use concord_platform::NativePlatform;
use concord_proto::types::*;
use serde_json::json;
use std::sync::Arc;

#[tokio::main]
async fn main() {
    let mut bytes = Vec::new();
    io::stdin().read_to_end(&mut bytes).expect("read feed");
    let dir = tempfile::tempdir().expect("temp dir");
    let raw_path = dir.path().join("subscription.txt");
    std::fs::write(&raw_path, &bytes).expect("write transient feed");
    let raw_path = raw_path.to_string_lossy().to_string();
    let config_path = dir.path().join("profile.json");
    let config_path = config_path.to_string_lossy().to_string();

    let bus = EventBus::new();
    let control = Control::new(
        Engine::new(EngineConfig {
            sink: bus.clone(),
            host: HostProfile::native(),
            platform: Arc::new(NativePlatform::new()),
        }),
        bus,
        ControlOptions::default(),
    );
    control.core_init(CoreInitParams {
        home: dir.path().to_string_lossy().to_string(),
        sdk_int: None,
    }).await.expect("Core init");

    let converted = control.convert_subscription(ConvertSubscriptionParams {
        profile: ProfileRef { path: raw_path },
    }).await.expect("Core convert.subscription");
    let expected_names: Vec<String> = converted.proxies.iter()
        .filter_map(|proxy| proxy.get("name").and_then(|value| value.as_str()).map(str::to_owned))
        .collect();
    println!("convert.subscription={} names={}", converted.proxies.len(), expected_names.join(" | "));
    std::fs::write(&config_path, serde_json::to_vec(&json!({"proxies": converted.proxies})).unwrap())
        .expect("write transient Core-converted profile");

    let recipe = json!({"source":{"path":config_path, "inbounds":false, "system":false}});
    let preview = control.profile_preview(ProfilePreviewParams {
        compose: recipe,
        sections: vec![],
        document: true,
    }).await.expect("Core profile.preview");
    println!("profile.preview proxies={} groups={} names={}", preview.proxies.len(), preview.proxy_groups.len(),
        preview.proxies.iter().map(|p| p.name.as_str()).collect::<Vec<_>>().join(" | "));

    control.config_apply(ConfigApplyParams {
        source: ApplySource::Whole { path: config_path, setup: ApplySetup::default() },
    }).await.expect("Core config.apply");
    let watch = control.proxy_watch(ProxyWatchParams::default()).await.expect("Core proxy.watch");
    let snapshot = watch.snapshot.expect("proxy.watch snapshot");
    let grouped: std::collections::BTreeSet<String> = snapshot.groups.iter()
        .flat_map(|group| group.all.iter().flatten().cloned())
        .collect();
    let group_names: std::collections::BTreeSet<String> = snapshot.groups.iter().map(|group| group.name.clone()).collect();
    assert_eq!(expected_names.len(), 16, "real subscription node count changed");
    let singapore_names: Vec<&String> = expected_names.iter()
        .filter(|name| name.contains("新加坡"))
        .collect();
    assert_eq!(singapore_names.len(), 3, "real subscription must contain Singapore A/B/C");
    let absent_from_members: Vec<&str> = expected_names.iter()
        .filter(|name| !grouped.contains(*name) && !group_names.contains(*name))
        .map(String::as_str).collect();
    assert!(absent_from_members.is_empty(), "subscription nodes missing from proxy.watch members: {absent_from_members:?}");
    println!("proxy.watch order={} groups={} nodes={} all_members={} absent_from_any_group={}",
        snapshot.order.join(" | "), snapshot.groups.len(), snapshot.nodes.len(), grouped.len(), absent_from_members.join(" | "));
    let global = snapshot.groups.iter().find(|group| group.name == "GLOBAL")
        .expect("GLOBAL Selector is present");
    let initial_now = global.now.clone();
    println!("proxy.watch GLOBAL type={} now={}", global.kind, initial_now.as_deref().unwrap_or("<none>"));
    let selected_name = singapore_names.iter()
        .find(|name| initial_now.as_deref() != Some(name.as_str()))
        .expect("at least one Singapore node differs from the current GLOBAL selection");
    let selected_name = (*selected_name).clone();
    for group in &snapshot.groups {
        let members = group.all.as_deref().unwrap_or_default();
        println!("group={} type={} members={} [{}]", group.name, group.kind, members.len(), members.join(" | "));
    }
    println!("proxy.watch node_names={}", snapshot.nodes.iter().map(|node| node.name.as_str()).collect::<Vec<_>>().join(" | "));
    let selected = control.proxy_select_as(Origin::Host, ProxySelectParams {
        group: "GLOBAL".to_owned(),
        proxy: selected_name.clone(),
    }).await.expect("Core proxy.select Singapore node");
    assert!(selected.changed, "selecting a different Singapore node must change GLOBAL");
    let after = control.proxy_watch(ProxyWatchParams::default()).await
        .expect("Core proxy.watch after selection").snapshot
        .expect("post-selection snapshot");
    let global_after = after.groups.iter().find(|group| group.name == "GLOBAL")
        .expect("GLOBAL Selector remains present after selection");
    assert_eq!(global_after.now.as_deref(), Some(selected_name.as_str()),
        "GLOBAL.now must reflect the selected Singapore node");
    println!("proxy.select changed={} seq={} selected={} GLOBAL.now={}",
        selected.changed, selected.seq, selected_name,
        global_after.now.as_deref().unwrap_or("<none>"));
    control.shutdown().await;
}
