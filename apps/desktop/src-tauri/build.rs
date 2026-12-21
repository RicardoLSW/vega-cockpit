fn main() {
    let root = "sdk-5.0.4";
    println!("cargo:rerun-if-changed={root}");
    tonic_prost_build::configure()
        .build_server(false)
        .type_attribute(".", "#[derive(serde::Serialize)]")
        .field_attribute(
            ".sc.game.telemetry.v1.ActorState.uec_balance",
            "#[serde(serialize_with = \"super::decimal\")]",
        )
        .field_attribute(
            ".sc.game.telemetry.v1.FrameHeader.sequence",
            "#[serde(serialize_with = \"super::decimal\")]",
        )
        .compile_protos(
            &[
                "sdk-5.0.4/sc/game/telemetry/v1/api.proto",
                "sdk-5.0.4/sc/game/telemetry/v1/types.proto",
            ],
            &[root],
        )
        .expect("Compile SC v1 schemas (protoc required)");
    tauri_build::build()
}
