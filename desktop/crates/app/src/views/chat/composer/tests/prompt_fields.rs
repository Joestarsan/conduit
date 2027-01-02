//! The fields of a saved prompt.

use serde_json::json;

use super::*;

fn asked(
    inputs: serde_json::Value,
    cx: &mut TestAppContext,
) -> (FakeDaemon, Entity<ChatComposer>, &mut VisualTestContext) {
    let daemon = FakeDaemon::new();
    daemon.returns::<conduit_protocol::methods::PromptsRender>(
        serde_json::from_value(json!({"content": "Done", "inputs": []})).unwrap(),
    );
    let (view, cx, _) = composer_on(daemon.clone(), cx);
    view.update_in(cx, |c, window, cx| {
        let prompt = json!({"command": "/bed", "title": "Bed"});
        let rendered = json!({"content": "", "inputs": inputs});
        c.rendered(
            serde_json::from_value(prompt).unwrap(),
            0,
            serde_json::from_value(rendered).unwrap(),
            window,
            cx,
        );
    });
    (daemon, view, cx)
}

fn submit(view: &Entity<ChatComposer>, cx: &mut VisualTestContext) -> Option<String> {
    view.update_in(cx, |c, window, cx| c.submit_form(window, cx));
    cx.run_until_parked();
    view.read_with(cx, |c, _| c.form.as_ref().and_then(|f| f.error.clone()))
}

fn sent(daemon: &FakeDaemon) -> Vec<serde_json::Value> {
    let all = daemon.calls::<conduit_protocol::methods::PromptsRender>();
    all.into_iter().map(|a| a["values"].clone()).collect()
}

/// A choice without a default has none chosen: one that is required is asked for,
/// another goes without an answer.
#[gpui_kit::test]
fn a_choice_without_a_default_has_none_chosen(cx: &mut TestAppContext) {
    for required in [true, false] {
        let soil = json!([{
            "name": "soil", "label": "Soil", "type": "select",
            "options": ["Sand", "Loam"], "required": required,
        }]);
        let (daemon, view, cx) = asked(soil, cx);
        let error = submit(&view, cx);
        if !required {
            assert_eq!(error, None);
            assert_eq!(sent(&daemon), [json!({"soil": ""})]);
            continue;
        }
        assert!(error.is_some_and(|e| e.contains("Soil")));
        assert!(sent(&daemon).is_empty());
        view.update(cx, |c, _| {
            c.form.as_mut().unwrap().fields[0].value = FieldInput::Select(Some(1));
        });
        submit(&view, cx);
        assert_eq!(sent(&daemon), [json!({"soil": "Loam"})]);
    }
}

/// With none chosen, Tab reaches the first choice and Space takes it.
#[gpui_kit::test]
fn the_first_choice_can_be_taken_by_key(cx: &mut TestAppContext) {
    let soil = json!([{
        "name": "soil", "label": "Soil", "type": "select", "options": ["Sand", "Loam"],
    }]);
    let (_daemon, view, cx) = asked(soil, cx);
    cx.update(|_, cx| {
        cx.set_global(conduit_components::views::focus::KeyboardAccess { all_controls: true })
    });
    let chosen = |cx: &mut VisualTestContext| {
        view.read_with(cx, |c, _| match c.form.as_ref().unwrap().fields[0].value {
            FieldInput::Select(i) => i,
            _ => None,
        })
    };
    cx.update(|window, cx| window.draw(cx).clear(cx));
    assert_eq!(chosen(cx), None);
    for _ in 0..12 {
        cx.update(|window, cx| {
            window.focus_next(cx);
            window.draw(cx).clear(cx);
        });
        cx.simulate_keystrokes("space");
        // Space presses as it is let go.
        cx.simulate_event(gpui_kit::KeyUpEvent {
            keystroke: gpui_kit::Keystroke::parse("space").unwrap(),
        });
        if view.read_with(cx, |c, _| c.form.is_none()) || chosen(cx).is_some() {
            break;
        }
    }
    assert_eq!(chosen(cx), Some(0));
}

/// A number is held to what the prompt says of it, and the field is named.
#[gpui_kit::test]
fn a_number_keeps_to_its_limits(cx: &mut TestAppContext) {
    let rows = json!([{
        "name": "rows", "label": "Rows", "type": "number", "min": 2.0, "max": 12.5,
    }]);
    let (daemon, view, cx) = asked(rows, cx);
    for (typed, says) in [
        ("1", Some("Rows: Minimum value is 2")),
        ("13", Some("Rows: Maximum value is 12.5")),
        (
            "many",
            Some("Rows: Some information is in the wrong format. Please check and try again."),
        ),
        (
            "inf",
            Some("Rows: Some information is in the wrong format. Please check and try again."),
        ),
        (" 12.5 ", None),
    ] {
        view.update_in(cx, |c, window, cx| {
            let FieldInput::Text(s) = &c.form.as_ref().unwrap().fields[0].value else {
                panic!("a line of text")
            };
            s.update(cx, |s, cx| s.set_value(typed, window, cx));
        });
        assert_eq!(submit(&view, cx).as_deref(), says, "{typed}");
    }
    assert_eq!(sent(&daemon).len(), 1);
}
