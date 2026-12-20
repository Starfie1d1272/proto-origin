// 只展示桌面端验证过的程序。MCP 客户端自行声明的名称不作为信任依据。
function programNameFromPath(path) {
  if (!path) return "";
  const parts = String(path).split(/[\\/]/).filter(Boolean);
  return parts[parts.length - 1] || String(path);
}

export function renderTrustedClients({
  addPanel,
  nav,
  button,
  modal,
  t,
  h,
  invoke,
  alive,
  run,
  toast,
  policy,
  activateTab,
  setTabBadge,
}) {
  const panel = addPanel(t("受信任客户端", "Trusted clients"), "clients");
  const onDemandEnabled = Boolean(policy?.on_demand?.enabled);
  let windows = false;
  let revision = 0;

  const pickAndAdd = async () => {
    const identity = await invoke("mcp_client_pick");
    if (identity && alive()) {
      confirm(
        t("核对客户端签名", "Verify client signature"),
        { identity, name: programNameFromPath(identity.path) },
        "mcp_client_add",
        t("确认添加", "Add client"),
      );
    }
  };

  // 顶部概览 Hero（对齐按需授权与安全转发模式）
  const hero = document.createElement("div");
  hero.className = "trusted-hero";
  const heroText = document.createElement("div");
  heroText.className = "trusted-hero-text";
  heroText.innerHTML = `<h3>${h(t("本机受信任 MCP 客户端", "Trusted local MCP clients"))}</h3>
    <p class="muted">${h(t("仅对本机当前协议库生效，基于系统代码签名验证程序身份，不采信客户端自报名称。受信任程序可按策略查询元数据并在同一程序的任务间共享短时授权。", "Applies to this vault on this device. Identifies programs via OS code signatures rather than self-reported names. Trusted programs share timed access across their tasks under your policy."))}</p>`;
  const heroActions = document.createElement("div");
  heroActions.className = "trusted-hero-actions";
  const addBtn = button(t("添加客户端", "Add client"), pickAndAdd, "primary");
  const refreshBtn = button(t("刷新", "Refresh"), () => refresh(true));
  heroActions.append(refreshBtn, addBtn);
  hero.append(heroText, heroActions);
  panel.append(hero);

  // 按需授权未启用时的联动提示条
  if (!onDemandEnabled) {
    const banner = document.createElement("div");
    banner.className = "trusted-off-banner";
    const text = document.createElement("p");
    text.textContent = t(
      "按需授权当前未启用。此处配置的受信任客户端将在启用「按需授权」并保存后生效。",
      "On-demand access is currently off. Trusted client rules apply once on-demand access is enabled and saved.",
    );
    banner.append(text);
    if (activateTab) {
      banner.append(button(t("前往按需授权", "Open on-demand"), () => activateTab("demand")));
    }
    panel.append(banner);
  }

  // 实时指标概览条
  const bar = document.createElement("div");
  bar.className = "demand-access-bar trusted-metrics-bar";
  bar.innerHTML = `
    <div class="demand-access-metrics">
      <span class="mcp-status inactive" data-stat="trusted">${h(t("已信任 0", "Trusted 0"))}</span>
      <span class="mcp-status inactive" data-stat="recent">${h(t("待核对新程序 0", "New detected 0"))}</span>
      <span class="mcp-status error" data-stat="changed" hidden>${h(t("签名异常 0", "Changed 0"))}</span>
    </div>
    <span class="muted trusted-platform-tag" data-platform></span>`;
  panel.append(bar);

  const list = document.createElement("div");
  list.className = "demand-access-list trusted-list";
  panel.append(list);

  const details = (identity, rule) => {
    const box = document.createElement("div");
    box.className = "trusted-meta-box";
    const dl = document.createElement("dl");
    dl.className = "trusted-details";
    const rows = [
      [
        t("程序路径", "Executable"),
        identity?.path,
        !identity?.path ? t("本次解锁后尚未检测到", "Not seen since unlock") : "",
      ],
      [windows ? t("签名发布者", "Publisher") : "Team ID", identity?.signer || rule?.signer, ""],
    ];
    if (windows && rule) rows.push([t("程序文件", "File name"), rule.rule, ""]);
    if (!windows || identity) {
      rows.push([
        windows ? t("证书指纹 · SHA-256", "Certificate · SHA-256") : t("签名标识", "Signing ID"),
        identity?.identifier || rule?.rule,
        "",
      ]);
    }
    dl.innerHTML = rows
      .map(([label, value, fallback]) =>
        value
          ? `<dt>${h(label)}</dt><dd dir="ltr">${h(value)}</dd>`
          : `<dt>${h(label)}</dt><dd class="trusted-placeholder">${h(fallback || "—")}</dd>`,
      )
      .join("");
    box.append(dl);
    return box;
  };

  const confirm = (title, row, action, label) => {
    const removing = action === "mcp_client_remove";
    const restoring = action === "mcp_client_restore";
    const displayName = row.name || programNameFromPath(row.identity?.path) || t("未知程序", "Unknown program");
    modal(title, ({ form, submit }) => {
      const modalHead = document.createElement("div");
      modalHead.className = "trusted-modal-head";
      const badgeTone = removing ? "error" : restoring ? "active" : "warn";
      const badgeText = removing
        ? t("撤销信任", "Revoke trust")
        : restoring
          ? t("恢复内置信任", "Restore built-in")
          : t("新增信任", "Add trust");
      modalHead.innerHTML = `<strong>${h(displayName)}${row.id && action === "mcp_client_remove" && !row.rule ? ` <code>${h(row.id.slice(0, 8))}</code>` : ""}</strong><span class="mcp-status ${badgeTone}">${h(badgeText)}</span>`;
      form.append(modalHead);
      form.append(details(row.identity, row.rule ? row : null));

      const note = document.createElement("p");
      note.className = removing ? "demand-warning" : "sync-banner warn trusted-modal-note";
      note.textContent = removing
        ? t(
            "该客户端的待审批请求和短时授权将立即失效。之后每次按需访问都需审批，手动授权码不受影响。",
            "Pending requests and timed access for this client will end immediately. Future on-demand requests require approval each time. Manual codes remain valid.",
          )
        : restoring
          ? t(
              "恢复后将重新信任该内置签名规则。按需授权和手动授权码仍遵循当前策略。",
              "Trust for this built-in signature rule will be restored under your current policy.",
            )
          : t(
              "仅信任你确认的 MCP 启动程序。同一程序的所有会话将共享授权。添加后仍遵循按需授权设置。",
              "Verify the program that launches MCP. All its sessions share access under your on-demand settings.",
            );
      form.append(note);
      const save = submit(label, async (close) => {
        await invoke(action, action === "mcp_client_add" ? { identity: row.identity } : { id: row.id });
        if (!alive()) return;
        close();
        toast(t("客户端信任设置已更新", "Client trust updated"));
        await run(() => refresh(true));
      });
      if (removing) save.className = "danger";
    });
  };

  const renderGroupEmpty = (group) => {
    const empty = document.createElement("div");
    empty.className = "trusted-empty";
    if (group === "custom") {
      const p = document.createElement("p");
      p.className = "muted";
      p.textContent = t(
        "暂未添加自定义客户端。可选择本机已签名的应用或可执行文件，也可从下方检测到的程序中添加。",
        "No custom clients added yet. Pick a signed application or executable, or trust a detected program below.",
      );
      empty.append(p, button(t("选择本机程序", "Choose local program"), pickAndAdd));
    } else if (group === "builtins") {
      const p = document.createElement("p");
      p.className = "muted";
      p.textContent = t("当前平台暂无内置客户端规则。", "No built-in client rules for this platform.");
      empty.append(p);
    } else {
      const p = document.createElement("p");
      p.className = "muted";
      p.textContent = t(
        "让其他 AI 客户端调用一次 MCP 工具后刷新。未通过系统签名验证的程序不会列出。",
        "Call an MCP tool from another AI client and refresh. Programs without verified signatures are not listed.",
      );
      empty.append(p);
    }
    return empty;
  };

  const refresh = async (force = false) => {
    if (!alive()) return;
    if (!force && panel.hidden) return;
    const current = ++revision;
    const state = await invoke("mcp_clients");
    if (!alive() || current !== revision) return;
    windows = state.platform === "windows";
    const customRows = state.custom || [];
    const builtinRows = state.builtins || [];
    const recentRows = state.recent || [];

    const changedCount = customRows.filter((r) => r.changed).length;
    const trustedCount =
      customRows.filter((r) => !r.changed).length + builtinRows.filter((r) => r.enabled).length;

    // 更新页签角标：签名异常优先于新检测到程序
    if (changedCount > 0) setTabBadge?.("clients", changedCount, "error");
    else if (recentRows.length > 0) setTabBadge?.("clients", recentRows.length, "warn");
    else setTabBadge?.("clients", 0, "warn");

    // 更新顶部指标条
    const setStat = (key, count, label, tone, hideWhenZero = false) => {
      const el = bar.querySelector(`[data-stat="${key}"]`);
      if (!el) return;
      el.hidden = hideWhenZero && count <= 0;
      el.className = `mcp-status ${count > 0 ? tone : "inactive"}`;
      el.textContent = `${label} ${count}`;
    };
    setStat("trusted", trustedCount, t("已信任", "Trusted"), "active");
    setStat("recent", recentRows.length, t("待核对新程序", "New detected"), "warn");
    setStat("changed", changedCount, t("签名异常", "Signature changed"), "error", true);
    const platformTag = bar.querySelector("[data-platform]");
    if (platformTag) {
      platformTag.textContent = windows
        ? t("校验方式：Windows 发布者证书", "Check: Windows code certificate")
        : t("校验方式：macOS Team ID 与签名标识", "Check: macOS Team ID & signing ID");
    }

    list.replaceChildren();
    const groups = [
      [
        "custom",
        t("已添加", "Added"),
        t("手动添加或从检测列表加入的专用程序。", "Programs added manually or from detected sessions."),
        customRows,
      ],
      [
        "builtins",
        t("内置客户端", "Built-in clients"),
        t("预置官方签名规则，可随时停用或恢复。", "Preset official signature rules that can be disabled or restored."),
        builtinRows,
      ],
      [
        "recent",
        t("本次解锁后检测到的其他程序", "Other programs seen since unlock"),
        t("已通过系统签名校验但尚未加入信任列表。", "Verified signatures not yet in your trusted list."),
        recentRows,
      ],
    ];

    for (const [group, title, subtitle, rows] of groups) {
      const wrap = document.createElement("div");
      wrap.className = "demand-access-group";

      const heading = document.createElement("div");
      heading.className = "demand-access-group-head trusted-group-head";
      const hasAlert = group === "custom" && rows.some((r) => r.changed);
      const countClass = hasAlert
        ? "mcp-type-count is-bad"
        : group === "recent" && rows.length > 0
          ? "mcp-type-count is-warn"
          : "mcp-type-count";
      heading.innerHTML = `<div class="trusted-group-title"><h3>${h(title)}</h3><span class="${countClass}">${rows.length}</span></div><p class="muted trusted-group-sub">${h(subtitle)}</p>`;
      wrap.append(heading);

      if (!rows.length) {
        wrap.append(renderGroupEmpty(group));
        list.append(wrap);
        continue;
      }

      for (const row of rows) {
        const card = document.createElement("article");
        const trusted = (group === "custom" && !row.changed) || Boolean(row.enabled);
        const stateClass = row.changed
          ? "is-danger"
          : trusted
            ? "is-active"
            : group === "recent"
              ? "is-pending"
              : "";
        card.className = `demand-access-card${stateClass ? ` ${stateClass}` : ""}`;

        const head = document.createElement("div");
        head.className = "demand-access-card-head";
        const statusTone = row.changed
          ? "error"
          : trusted
            ? "active"
            : group === "recent"
              ? "warn"
              : "inactive";
        const statusLabel = row.changed
          ? t("签名已变化，信任未生效", "Signature changed, trust inactive")
          : trusted
            ? t("已信任", "Trusted")
            : group === "recent"
              ? t("未信任", "Not trusted")
              : t("已停用", "Disabled");
        // 后端 builtins 以 identity 是否存在表示本次解锁后已识别，custom 以 seen 表示。
        const seenThisSession =
          group === "custom" ? Boolean(row.seen) : group === "builtins" ? Boolean(row.identity) : true;
        const kindTag =
          group === "builtins"
            ? `<span class="mcp-gui-tag">${h(t("内置", "Built-in"))}</span>`
            : group === "recent"
              ? `<span class="mcp-gui-tag">${h(t("新检测到", "Detected"))}</span>`
              : "";
        const idCode = group === "custom" ? `<code>${h(row.id.slice(0, 8))}</code>` : "";
        const seenBadge = seenThisSession
          ? `<span class="trusted-session-tag">${h(t("本次已识别", "Seen this session"))}</span>`
          : "";

        head.innerHTML = `<div class="demand-access-title"><strong>${h(row.name)}</strong>${idCode}${kindTag}<span class="mcp-status ${statusTone}">${h(statusLabel)}</span>${seenBadge}</div>`;

        const cardActions = document.createElement("div");
        cardActions.className = "demand-access-actions";
        if (group === "recent") {
          cardActions.append(
            button(
              t("添加信任", "Trust"),
              () => confirm(t("核对客户端签名", "Verify client signature"), row, "mcp_client_add", t("确认添加", "Add client")),
              "primary",
            ),
          );
        } else if (trusted || row.changed) {
          const label = group === "custom" ? t("移除", "Remove") : t("停用", "Disable");
          cardActions.append(
            button(label, () => confirm(t("撤销客户端信任", "Revoke trust"), row, "mcp_client_remove", label), "danger"),
          );
        } else {
          cardActions.append(
            button(
              t("恢复信任", "Restore trust"),
              () => confirm(t("恢复内置信任", "Restore built-in trust"), row, "mcp_client_restore", t("恢复信任", "Restore trust")),
            ),
          );
        }
        head.append(cardActions);
        card.append(head);

        if (row.changed) {
          const warn = document.createElement("p");
          warn.className = "trusted-changed-note";
          warn.textContent = t(
            "检测到同路径程序的签名信息与登记时不一致，已自动暂停信任。请核对来源安全后移除原条目，再重新添加。",
            "The program's signature at this path no longer matches the registered entry, so trust is paused. Verify it, remove the old entry, and re-add if expected.",
          );
          card.append(warn);
        }

        card.append(details(row.identity, group === "builtins" ? row : null));
        wrap.append(card);
      }
      list.append(wrap);
    }
  };

  nav.querySelector('[aria-controls="mcp-clients"]')?.addEventListener("click", () => run(() => refresh(true)));
  // 首次挂载时主动拉取一次，用于初始化页签角标与概览数据。
  run(() => refresh(true));
}
