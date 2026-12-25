mod schema;

fn main() {
    schema::compile("sdk-5.0.4");
    tauri_build::build()
}
