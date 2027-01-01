//! A temporary-folder guard for tests: the folder is removed when the guard drops, also on a panic.
#![allow(dead_code)]

use std::ops::Deref;
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicU64, Ordering};

static NEXT: AtomicU64 = AtomicU64::new(0);

/// A temporary folder that removes itself when dropped.
pub struct TempRoot {
    path: PathBuf,
}

impl TempRoot {
    /// Creates a fresh folder at `path`, removing any leftover one, and returns its guard.
    pub fn new(path: PathBuf) -> Self {
        let _ = std::fs::remove_dir_all(&path);
        std::fs::create_dir_all(&path).expect("temp root");
        TempRoot { path }
    }

    /// A fresh folder named `<name>_<pid>_<n>` under the system temp directory.
    pub fn named(name: &str) -> Self {
        let n = NEXT.fetch_add(1, Ordering::Relaxed);
        TempRoot::new(std::env::temp_dir().join(format!("{name}_{}_{}", std::process::id(), n)))
    }

    /// The folder's path as a string, for code that takes `&str`.
    pub fn as_str(&self) -> &str {
        self.path.to_str().expect("temp root is UTF-8")
    }

    /// A path inside the folder.
    pub fn join(&self, rel: impl AsRef<Path>) -> PathBuf {
        self.path.join(rel)
    }
}

impl Deref for TempRoot {
    type Target = str;

    fn deref(&self) -> &str {
        self.as_str()
    }
}

impl Drop for TempRoot {
    fn drop(&mut self) {
        let _ = std::fs::remove_dir_all(&self.path);
    }
}
