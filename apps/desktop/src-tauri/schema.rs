pub fn compile(root: &str) {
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
                format!("{root}/sc/game/telemetry/v1/api.proto"),
                format!("{root}/sc/game/telemetry/v1/types.proto"),
            ],
            &[root.to_owned()],
        )
        .expect("Compile SC v1 schemas (protoc required)");
}
