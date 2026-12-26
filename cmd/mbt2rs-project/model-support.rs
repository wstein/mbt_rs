// The imported interfaces of the log model. The probe generates the data
// declarations from their original packages alongside the selected module.
use std::collections::{BTreeMap, HashSet};

impl Shorts {
    fn of(&self, oid: String) -> String {
        self.names
            .get(oid.clone())
            .unwrap_or_else(|| oid.chars().take(self.length as usize).collect())
    }
}
fn no_shorts() -> Shorts {
    Shorts {
        names: MbtMap::new(),
        length: 7,
    }
}

#[derive(Clone, Debug)]
pub enum Json {
    Text(String),
    Bool(bool),
    Number(i32),
    Values(Vec<Json>),
    Fields(BTreeMap<String, Json>),
}
impl Json {
    fn string(value: String) -> Self {
        Self::Text(value)
    }
    fn boolean(value: bool) -> Self {
        Self::Bool(value)
    }
    fn array(values: impl IntoIterator<Item = Json>) -> Self {
        Self::Values(values.into_iter().collect())
    }
    fn object(fields: MbtMap<String, Json>) -> Self {
        Self::Fields(fields.into_iter().collect())
    }
}
impl DiffStat {
    fn json(&self) -> Json {
        Json::Fields(BTreeMap::from([
            ("files".into(), Json::Number(self.files)),
            ("added".into(), Json::Number(self.added)),
            ("deleted".into(), Json::Number(self.deleted)),
            ("binary".into(), Json::Number(self.binary)),
        ]))
    }
}
impl std::fmt::Display for Json {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        match self {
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
