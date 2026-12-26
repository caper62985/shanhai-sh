use std::io::{self, Read};

fn main() {
    let mut bytes = Vec::new();
    io::stdin().read_to_end(&mut bytes).expect("read feed");
    let proxies = concord_config::share_link::decode_subscription_bytes(&bytes)
        .expect("decode subscription");
    println!("decoded_count={}", proxies.len());
    for proxy in proxies {
        let name = proxy.get("name").and_then(|value| value.as_str()).unwrap_or("<unnamed>");
        let kind = proxy.get("type").and_then(|value| value.as_str()).unwrap_or("<unknown>");
        println!("{name}\t{kind}");
    }
}
