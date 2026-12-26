// The imported interfaces of the log model. The probe generates the data
// declarations from their original packages alongside the selected module.
use std::collections::HashSet;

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
