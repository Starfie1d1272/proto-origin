//! 本机信任规则按密钥库加密保存，不随条目同步。只有系统验签得到的身份能命中规则。
use super::demand::Source;
use crate::vault::Vault;
use anyhow::{ensure, Context, Result};
use serde::{Deserialize, Serialize};
use serde_json::{json, Value};
use std::{
    collections::{BTreeMap, BTreeSet},
    path::Path,
};

const KEY: &str = "mcp_trusted_clients";
const CONTEXT: &str = "meta/mcp_trusted_clients";

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub(crate) struct Identity {
    pub path: String,
    // macOS 使用签名标识和 Team ID，Windows 使用证书指纹和发布者。
    pub identifier: String,
    pub signer: String,
}

struct Builtin {
    name: &'static str,
    signer: &'static str,
    identifiers: &'static [&'static str],
}
#[cfg(target_os = "macos")]
const BUILTINS: &[Builtin] = &[
    Builtin {
        name: "Codex",
        signer: "2DC432GLL2",
        identifiers: &["codex"],
    },
    Builtin {
        name: "Antigravity",
        signer: "EQHXZ8M8AV",
        identifiers: &["language_server"],
    },
];
#[cfg(windows)]
const BUILTINS: &[Builtin] = &[
    Builtin {
        name: "Codex",
        signer: "OpenAI OpCo, LLC",
        identifiers: &["codex.exe"],
    },
    Builtin {
        name: "Antigravity",
        signer: "Google LLC",
        identifiers: &["language_server_windows_x64.exe", "language_server.exe"],
    },
];

impl Identity {
    pub(crate) fn builtin(&self) -> Option<&'static str> {
        #[cfg(target_os = "macos")]
        let identifier = self.identifier.as_str();
        #[cfg(windows)]
        let identifier = Path::new(&self.path).file_name()?.to_str()?;
        BUILTINS
            .iter()
            .find(|b| {
                b.signer == self.signer
                    && b.identifiers.iter().any(|id| {
                        if cfg!(windows) {
                            id.eq_ignore_ascii_case(identifier)
                        } else {
                            *id == identifier
                        }
                    })
            })
            .map(|b| b.name)
    }

    fn name(&self) -> &str {
        Path::new(&self.path)
            .file_stem()
            .and_then(|s| s.to_str())
            .unwrap_or(&self.identifier)
    }

    pub fn check_candidate(&self) -> Result<()> {
        ensure!(self.builtin().is_none(), "BUILTIN_CLIENT");
        // 解释器代表多个脚本，不能把任意脚本的身份合并成一个受信任客户端。
        for name in [self.name(), self.identifier.as_str()] {
            let lower = name.to_ascii_lowercase();
            let program = lower
                .trim_end_matches(|c: char| c.is_ascii_digit() || c == '.')
                .rsplit('.')
                .next()
                .unwrap_or("");
            ensure!(
                !matches!(
                    program,
                    "node"
                        | "nodejs"
                        | "python"
                        | "pythonw"
                        | "ruby"
                        | "perl"
                        | "java"
                        | "javaw"
                        | "dotnet"
                        | "bun"
                        | "deno"
                        | "sh"
                        | "bash"
                        | "zsh"
                        | "fish"
                        | "cmd"
                        | "powershell"
                        | "pwsh"
                        | "wscript"
                        | "cscript"
                        | "osascript"
                        | "protoorigin-mcp"
                ),
                "SHARED_RUNTIME"
            );
        }
        Ok(())
    }
}

#[derive(Default, Serialize, Deserialize)]
pub(crate) struct Trust {
    disabled: BTreeSet<String>,
    custom: BTreeMap<String, Identity>,
}

impl Trust {
    pub fn load(v: &Vault) -> Result<Self> {
        let Some(body) = v.meta_opt(KEY)? else {
            return Ok(Self::default());
        };
        Ok(serde_json::from_slice(&v.unseal(CONTEXT, &body)?)?)
    }

    fn save(&self, v: &Vault) -> Result<()> {
        v.set_meta_value(KEY, &v.seal(CONTEXT, &serde_json::to_vec(self)?)?)
    }

    pub fn resolve(&self, identity: &Identity, pid: u32) -> Source {
        if let Some(name) = identity.builtin() {
            if !self.disabled.contains(name) {
                return Source::Client(name);
            }
        } else if let Some((id, _)) = self.custom.iter().find(|(_, entry)| *entry == identity) {
            return Source::Custom {
                id: id.clone(),
                label: format!("{} · {:.8}", identity.name(), id),
            };
        }
        Source::Unknown(pid)
    }

    pub fn list(&self, seen: &BTreeMap<String, Identity>) -> Value {
        let builtins: Vec<_> = BUILTINS
            .iter()
            .map(|b| {
                let actual = seen.values().find(|i| i.builtin() == Some(b.name));
                json!({"id":b.name,"name":b.name,"signer":b.signer,"rule":b.identifiers.join(" / "),
                   "enabled":!self.disabled.contains(b.name),"identity":actual})
            })
            .collect();
        let custom: Vec<_> = self
            .custom
            .iter()
            .map(|(id, entry)| {
                let actual = seen.get(&entry.path);
                json!({
                    "id": id, "name": entry.name(), "identity": entry,
                    "seen": actual == Some(entry),
                    "changed": actual.is_some_and(|current| current != entry)
                })
            })
            .collect();
        let recent: Vec<_> = seen
            .values()
            .filter(|i| {
                i.check_candidate().is_ok() && !self.custom.values().any(|entry| entry == *i)
            })
            .map(|i| json!({"name":i.name(),"identity":i}))
            .collect();
        json!({"builtins":builtins,"custom":custom,"recent":recent,"platform":std::env::consts::OS})
    }

    pub fn add(&mut self, v: &Vault, identity: Identity) -> Result<()> {
        identity.check_candidate()?;
        ensure!(
            !self.custom.values().any(|i| i.path == identity.path),
            "CLIENT_EXISTS"
        );
        self.custom
            .insert(uuid::Uuid::new_v4().to_string(), identity);
        self.save(v)
    }

    pub fn change(&mut self, v: &Vault, id: &str, restore: bool) -> Result<()> {
        if BUILTINS.iter().any(|b| b.name == id) {
            if restore {
                self.disabled.remove(id);
            } else {
                self.disabled.insert(id.to_owned());
            }
        } else {
            ensure!(!restore, "INVALID_CLIENT");
            self.custom.remove(id).context("INVALID_CLIENT")?;
        }
        self.save(v)
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::{grants::AccessPlan, Engine};

    fn sample() -> Identity {
        Identity {
            path: "/Applications/fixture/qa-host".into(),
            identifier: "com.test.fixture".into(),
            signer: "fixture-team".into(),
        }
    }

    #[test]
    fn only_the_registered_program_can_share_grants() -> Result<()> {
        let dir = tempfile::tempdir()?;
        let v = Vault::prepare("trusted-client-fixture")?.finish(dir.path())?;
        let mut trust = Trust::load(&v)?;
        let original = sample();
        assert_eq!(trust.resolve(&original, 9), Source::Unknown(9));
        trust.add(&v, original.clone())?;
        assert!(!v.meta_opt(KEY)?.unwrap().contains("qa-host"));
        assert!(trust.add(&v, original.clone()).is_err());
        let trust = Trust::load(&v)?;
        let known = trust.resolve(&original, 9);
        assert!(matches!(known, Source::Custom { .. }));
        assert_eq!(trust.resolve(&original, 10), known);
        for changed in [
            Identity {
                signer: "different-team".into(),
                ..sample()
            },
            Identity {
                identifier: "different-app".into(),
                ..sample()
            },
            Identity {
                path: "/other/qa-host".into(),
                ..sample()
            },
        ] {
            assert_eq!(trust.resolve(&changed, 9), Source::Unknown(9));
            let seen = BTreeMap::from([(changed.path.clone(), changed.clone())]);
            let state = trust.list(&seen);
            assert_eq!(state["custom"][0]["changed"], changed.path == original.path);
            assert_eq!(state["recent"].as_array().unwrap().len(), 1);
        }
        let mut unsafe_client = sample();
        unsafe_client.path = "/tmp/python3.12".into();
        assert!(unsafe_client.check_candidate().is_err());
        Ok(())
    }

    #[test]
    fn trust_does_not_enable_access_or_replace_manual_codes() -> Result<()> {
        let dir = tempfile::tempdir()?;
        let mut e = Engine::new(dir.path().into())?;
        e.activate(Vault::prepare("local-client-fixture")?.finish(dir.path())?)?;
        let identity = sample();
        let mut trust = Trust::default();
        trust.add(e.vault.as_ref().unwrap(), identity.clone())?;
        let client = trust.resolve(&identity, 1);
        let list = "list_authorized_items";
        assert!(e
            .prepare_client_access(client.clone(), "", list, &json!({}))
            .is_err());
        let manual = e.command(
            "mcp_issue",
            &json!({"minutes":10,"type_scope":{"login":["name"]}}),
        )?;
        e.command("mcp_policy_save", &json!({"on_demand":{"enabled":true}}))?;
        assert!(e
            .prepare_client_access(client.clone(), "invalid", list, &json!({}))
            .is_err());
        let AccessPlan::Ready(metadata) = e.prepare_client_access(client, "", list, &json!({}))?
        else {
            panic!()
        };
        assert_eq!(metadata["mode"], "on_demand");
        let id = trust.custom.keys().next().unwrap();
        e.command("mcp_client_remove", &json!({"id":id}))?;
        let mut trust = Trust::load(e.vault.as_ref().unwrap())?;
        let untrusted = trust.resolve(&identity, 1);
        let AccessPlan::Ready(pending) =
            e.prepare_client_access(untrusted.clone(), "", list, &json!({}))?
        else {
            panic!()
        };
        assert_eq!(pending["status"], "pending");
        let AccessPlan::Ready(allowed) = e.prepare_client_access(
            untrusted,
            manual["token"].as_str().unwrap(),
            list,
            &json!({}),
        )?
        else {
            panic!()
        };
        assert_eq!(allowed["mode"], "direct");
        trust.add(e.vault.as_ref().unwrap(), identity)?;
        e.activate(Vault::prepare("another-client-fixture")?.finish(dir.path())?)?;
        assert_eq!(e.command("mcp_clients", &json!({}))?["custom"], json!([]));
        Ok(())
    }

    #[test]
    fn removal_is_scoped_and_readding_cannot_revive_approvals() -> Result<()> {
        let dir = tempfile::tempdir()?;
        let mut e = Engine::new(dir.path().into())?;
        e.activate(Vault::prepare("trusted-client-fixture")?.finish(dir.path())?)?;
        e.command(
            "mcp_policy_save",
            &json!({"on_demand":{"enabled":true,"ask_metadata":true}}),
        )?;
        let identity = sample();
        let v = e.vault.as_ref().unwrap();
        let mut trust = Trust::load(v)?;
        trust.add(v, identity.clone())?;
        e.approvals
            .observed
            .insert(identity.path.clone(), identity.clone());
        let list = e.command("mcp_clients", &json!({}))?;
        assert_eq!(list["custom"][0]["seen"], true);
        let id = &list["custom"][0]["id"];
        let source = trust.resolve(&identity, 55);
        let tool = "list_authorized_items";
        let AccessPlan::Ready(pending) =
            e.prepare_client_access(source.clone(), "", tool, &json!({"query":"other"}))?
        else {
            panic!()
        };
        let mut approved = Value::Null;
        for user in [source.clone(), Source::Client("Codex")] {
            let AccessPlan::Ready(req) =
                e.prepare_client_access(user.clone(), "", tool, &json!({}))?
            else {
                panic!()
            };
            if user == source {
                approved = req["approval_id"].clone();
            }
            e.command(
                "mcp_decide",
                &json!({"id":req["approval_id"],"approved":true,"scope":"metadata","minutes":5}),
            )?;
        }
        let AccessPlan::Ready(reused) =
            e.prepare_client_access(trust.resolve(&identity, 56), "", tool, &json!({}))?
        else {
            panic!()
        };
        assert!(reused["items"].is_array());
        let after = e.command("mcp_client_remove", &json!({"id":id}))?;
        assert_eq!(after["custom"], json!([]));
        assert_eq!(after["recent"].as_array().unwrap().len(), 1);
        assert!(!e
            .approvals
            .waiting(pending["approval_id"].as_str().unwrap()));
        assert!(e
            .prepare_client_access(source.clone(), "", tool, &json!({"approval_id":approved}))
            .is_err());
        assert_eq!(e.approvals.snapshot()["active"][0]["client"], "Codex");
        let v = e.vault.as_ref().unwrap();
        let mut trust = Trust::load(v)?;
        assert_eq!(trust.resolve(&identity, 56), Source::Unknown(56));
        trust.add(v, identity.clone())?;
        let new = trust.resolve(&identity, 56);
        assert_ne!(new, source);
        let AccessPlan::Ready(again) = e.prepare_client_access(new, "", tool, &json!({}))? else {
            panic!()
        };
        assert_eq!(again["status"], "pending");
        let builtin = Identity {
            path: "/tmp/codex.exe".into(),
            identifier: "codex".into(),
            signer: BUILTINS[0].signer.into(),
        };
        assert!(builtin.check_candidate().is_err());
        for (action, expected) in [
            ("mcp_client_remove", Source::Unknown(8)),
            ("mcp_client_restore", Source::Client("Codex")),
        ] {
            e.command(action, &json!({"id":"Codex"}))?;
            assert_eq!(
                Trust::load(e.vault.as_ref().unwrap())?.resolve(&builtin, 8),
                expected
            );
            assert_eq!(e.approvals.snapshot()["active"], json!([]));
        }
        e.lock()?;
        assert!(e.approvals.observed.is_empty());
        assert!(e.command("mcp_clients", &json!({})).is_err());
        Ok(())
    }

    #[cfg(target_os = "macos")]
    #[test]
    #[ignore = "requires a locally installed signed application"]
    fn mac_application_and_executable_have_the_same_identity() -> Result<()> {
        let app = std::env::var("PROTOORIGIN_TEST_APP")?;
        let identity =
            crate::native::mcp_identity(None, Path::new(&app)).context("bundle signature")?;
        identity.check_candidate()?;
        let exe = Path::new(&identity.path);
        assert!(exe.starts_with(&app));
        assert_eq!(
            crate::native::mcp_identity(None, exe),
            Some(identity.clone())
        );
        assert!(crate::native::mcp_identity(None, &std::env::current_exe()?).is_none());
        let codex = std::env::var("PROTOORIGIN_CODEX_BIN")?;
        let cli = crate::native::mcp_identity(None, Path::new(&codex)).context("CLI signature")?;
        assert_eq!(cli.builtin(), Some("Codex"));
        Ok(())
    }
}
