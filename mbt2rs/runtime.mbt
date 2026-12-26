///|
/// Map values have reference identity in MoonBit. Store a shared handle and
/// finish each borrow before entering user code, including during iteration.
let shared_map_runtime : String =
  #|pub struct MbtMap<K, V>(std::rc::Rc<std::cell::RefCell<std::collections::HashMap<K,V>>>);
  #|impl<K, V> Clone for MbtMap<K, V> {
  #|    fn clone(&self) -> Self { Self(self.0.clone()) }
  #|}
  #|impl<K: Eq + std::hash::Hash, V> MbtMap<K, V> {
  #|    pub fn new() -> Self {
  #|        Self(std::rc::Rc::new(std::cell::RefCell::new(std::collections::HashMap::new())))
  #|    }
  #|    pub fn from(entries: Vec<(K,V)>) -> Self {
  #|        Self(std::rc::Rc::new(std::cell::RefCell::new(entries.into_iter().collect())))
  #|    }
  #|    pub fn len(&self) -> usize { self.0.borrow().len() }
  #|    pub fn is_empty(&self) -> bool { self.0.borrow().is_empty() }
  #|    pub fn insert(&self, key: K, value: V) { self.0.borrow_mut().insert(key, value); }
  #|    pub fn get(&self, key: K) -> Option<V> where V: Clone {
  #|        self.0.borrow().get(&key).cloned()
  #|    }
  #|}
  #|impl<K: Clone, V: Clone> IntoIterator for MbtMap<K, V> {
  #|    type Item = (K, V);
  #|    type IntoIter = std::collections::hash_map::IntoIter<K, V>;
  #|    fn into_iter(self) -> Self::IntoIter { self.0.borrow().clone().into_iter() }
  #|}
