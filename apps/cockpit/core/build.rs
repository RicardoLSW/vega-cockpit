#[path = "../../desktop/src-tauri/schema.rs"]
mod schema;

fn main() {
    schema::compile("../../desktop/src-tauri/sdk-5.0.4");
}
