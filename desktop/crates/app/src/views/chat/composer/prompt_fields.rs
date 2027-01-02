//! What the fields of a saved prompt take, and what is wrong with an answer.

use super::*;
use crate::l10n::L10n;

/// The hint of a choice that nothing is chosen of.
pub(super) fn unchosen_hint(field: &PromptField, t: &ConduitTheme) -> Option<AnyElement> {
    let hint = field.input.placeholder.clone()?;
    matches!(field.value, FieldInput::Select(None)).then(|| {
        div()
            .text_size(px(t.metrics.small))
            .text_color(t.roles.text_subtle)
            .child(SharedString::from(hint))
            .into_any_element()
    })
}

/// Why `value` is no answer to `input`, if it is none: as on the phones, where each
/// says it under its field.
fn refusal(input: &PromptInput, value: &str, l10n: &L10n) -> Option<String> {
    let value = value.trim();
    if value.is_empty() {
        return input
            .required
            .then(|| l10n.desktop_field_required(&input.label));
    }
    if input.r#type != "number" {
        return None;
    }
    let number = value.parse::<f64>().ok().filter(|n| n.is_finite());
    let why = match (number, input.min, input.max) {
        (None, ..) => l10n.validation_format_error(),
        (Some(n), Some(min), _) if n < min => l10n.prompt_variable_number_min(min),
        (Some(n), _, Some(max)) if n > max => l10n.prompt_variable_number_max(max),
        _ => return None,
    };
    Some(format!("{}: {why}", input.label))
}

impl ChatComposer {
    /// Submits the fill-in form.
    pub fn submit_form(&mut self, window: &mut Window, cx: &mut Context<Self>) {
        let Some(form) = &mut self.form else {
            return;
        };
        let mut values = BTreeMap::new();
        for field in &form.fields {
            let value = match &field.value {
                FieldInput::Text(s) => s.read(cx).value().to_string(),
                FieldInput::Area(s) => s.read(cx).value().to_string(),
                FieldInput::Select(i) => i
                    .and_then(|i| field.input.options.get(i).cloned())
                    .unwrap_or_default(),
            };
            if let Some(why) = refusal(&field.input, &value, cx.l10n()) {
                form.error = Some(why);
                cx.notify();
                return;
            }
            values.insert(field.input.name.clone(), value);
        }
        let (prompt, at) = (form.prompt.clone(), form.at);
        self.render_prompt(prompt, at, values, window, cx);
    }
}
