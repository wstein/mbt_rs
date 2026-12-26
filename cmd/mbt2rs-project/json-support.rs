use std::collections::BTreeMap;

#[derive(Clone, Debug, PartialEq)]
pub enum Json {
    Text(String),
    Bool(bool),
    Number(i32),
    Float(f64),
    Null,
    Values(Vec<Json>),
    Fields(BTreeMap<String, Json>),
}
impl Json {
    fn number(value: f64) -> Self {
        Self::Float(value)
    }
    fn stringify(&self) -> String {
        self.to_string()
    }
    fn string(value: impl Into<String>) -> Self {
        Self::Text(value.into())
    }
    fn boolean(value: bool) -> Self {
        Self::Bool(value)
    }
    fn array(values: impl IntoIterator<Item = Json>) -> Self {
        Self::Values(values.into_iter().collect())
    }
    fn object(fields: impl IntoIterator<Item = (String, Json)>) -> Self {
        Self::Fields(fields.into_iter().collect())
    }
}
impl std::fmt::Display for Json {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        match self {
            Self::Null => write!(f, "null"),
            Self::Float(value) => write!(f, "{value}"),
            Self::Text(value) => write!(f, "{value:?}"),
            Self::Bool(value) => write!(f, "{value}"),
            Self::Number(value) => write!(f, "{value}"),
            Self::Values(values) => write!(
                f,
                "[{}]",
                values
                    .iter()
                    .map(ToString::to_string)
                    .collect::<Vec<_>>()
                    .join(",")
            ),
            Self::Fields(fields) => {
                let pairs: Vec<_> = fields
                    .iter()
                    .map(|(key, value)| format!("{key:?}:{value}"))
                    .collect();
                write!(f, "{{{}}}", pairs.join(","))
            }
        }
    }
}

fn op_value(record: &Json, key: &str) -> Option<Json> {
    if let Json::Fields(fields) = record {
        fields.get(key).cloned()
    } else {
        None
    }
}
fn op_text(record: &Json, key: &str) -> String {
    if let Some(Json::Text(value)) = op_value(record, key) {
        value
    } else {
        String::new()
    }
}
fn op_array(record: &Json, key: &str) -> Vec<Json> {
    if let Some(Json::Values(values)) = op_value(record, key) {
        values
    } else {
        vec![]
    }
}
