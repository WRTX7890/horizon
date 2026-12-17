//! Control build: the smallest winit window. If this runs on the device but the
//! game does not, the failure is in game startup code; if it also dies, the
//! .ipa packing or the signature is at fault. Bisect tool for the iOS port.
#![cfg(target_os = "ios")]

fn main() {
    let Ok(event_loop) = winit::event_loop::EventLoop::new() else {
        std::process::exit(1);
    };
    let window = winit::window::Window::new(&event_loop).unwrap();
    window.set_title("hello-ios control");
    let mut step = 0u32;
    event_loop.run(move |event| match event {
        winit::event::Event::AboutToWait => {
            step += 1;
            if step == 1 {
                println!("hello-ios: first frame loop alive");
            }
        }
        winit::event::Event::WindowEvent {
            event: winit::event::WindowEvent::CloseRequested,
            ..
        } => std::process::exit(0),
        _ => (),
    });
}
