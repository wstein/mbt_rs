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

///|
/// The imported clocks report elapsed milliseconds since the Unix epoch.
let clock_runtime : String =
  #|fn mbt_now_ms() -> i64 {
  #|    let elapsed = std::time::SystemTime::now().duration_since(std::time::UNIX_EPOCH);
  #|    match elapsed {
  #|        Ok(time) => time.as_millis() as i64,
  #|        Err(error) => -(error.duration().as_millis() as i64),
  #|    }
  #|}

///|
/// A prefix constrained by length still needs a checked conversion when a
/// UTF-16 boundary splits a scalar. Keep failure available to the catch arm.
let checked_slice_runtime : String =
  #|trait MbtPrefix {
  #|    fn mbt_prefix(&self, limit: usize) -> Result<Self, ()> where Self: Sized;
  #|}
  #|impl MbtPrefix for String {
  #|    fn mbt_prefix(&self, limit: usize) -> Result<Self, ()> {
  #|        let units: Vec<_> = self.encode_utf16().take(limit).collect();
  #|        String::from_utf16(&units).map_err(|_| ())
  #|    }
  #|}
  #|impl<T: Clone> MbtPrefix for Vec<T> {
  #|    fn mbt_prefix(&self, limit: usize) -> Result<Self, ()> {
  #|        Ok(self[..self.len().min(limit)].to_vec())
  #|    }
  #|}

///|
/// Keep exclusive access to the borrowed receiver until its cleanup runs.
/// Drop also runs when a suspended future is cancelled.
let receiver_scope_runtime : String =
  #|struct MbtScope<'a, T, F: FnOnce(&mut T)> {
  #|    target: &'a mut T,
  #|    action: Option<F>,
  #|}
  #|impl<'a, T, F: FnOnce(&mut T)> MbtScope<'a, T, F> {
  #|    fn new(target: &'a mut T, action: F) -> Self {
  #|        Self { target, action: Some(action) }
  #|    }
  #|}
  #|impl<T, F: FnOnce(&mut T)> std::ops::Deref for MbtScope<'_, T, F> {
  #|    type Target = T;
  #|    fn deref(&self) -> &T { self.target }
  #|}
  #|impl<T, F: FnOnce(&mut T)> std::ops::DerefMut for MbtScope<'_, T, F> {
  #|    fn deref_mut(&mut self) -> &mut T { self.target }
  #|}
  #|impl<T, F: FnOnce(&mut T)> std::ops::Drop for MbtScope<'_, T, F> {
  #|    fn drop(&mut self) {
  #|        if let Some(action) = self.action.take() { action(self.target) }
  #|    }
  #|}
