//! BlueOmsi's icon and name in BlueOmsi.exe (Explorer, the taskbar, the Start menu).
fn main() {
    println!("cargo:rerun-if-env-changed=OPENOMSI_VERSION");
    if std::env::var("CARGO_CFG_TARGET_OS").as_deref() != Ok("windows") {
        return;
    }
    println!("cargo:rerun-if-changed=../../assets/icons/app/openomsi.ico");
    let mut res = winresource::WindowsResource::new();
    res.set_icon("../../assets/icons/app/openomsi.ico")
        .set("ProductName", "BlueOmsi")
        .set("FileDescription", "BlueOmsi")
        .set("OriginalFilename", "BlueOmsi.exe")
        .set(
            "ProductVersion",
            &std::env::var("OPENOMSI_VERSION").unwrap_or_default(),
        );
    if let Err(e) = res.compile() {
        println!("cargo:warning=no icon in BlueOmsi.exe: {e}");
    }
}
