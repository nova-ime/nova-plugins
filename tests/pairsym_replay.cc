// 由 scripts/test_pairsym_replay.sh 编译。用共享 UI 判断当前显示的是哪个列表和编号，
// 不把仍保存在 nova_tree 里的候选当成用户看到的候选。
#include <chrono>
#include <cstdio>
#include <fstream>
#include <map>
#include <string>
#include <thread>
#include <vector>
#include "rime_api.h"
#include "nova_ui_rime.h"

using std::string;
static RimeApi* api;
static RimeSessionId sid;
static int failures = 0;
static string committed;
static std::map<int, string> choices;
static bool tree;
static int page_no;

static string prop(const char* name) {
  char value[1024] = {};
  api->get_property(sid, name, value, sizeof(value));
  return value;
}

static string input() {
  const char* s = api->get_input(sid);
  return s ? s : "";
}

static void check(const string& name, bool ok) {
  std::printf("%s [%s]", ok ? "PASS" : "FAIL", name.c_str());
  if (!ok) {
    ++failures;
    std::printf(" input=%s commit=%s", input().c_str(), committed.c_str());
    for (auto& c : choices) std::printf(" %d=%s", c.first, c.second.c_str());
  }
  std::puts("");
}

static void key(int code, bool click = false) {
  if (click) nova_ui_rime_pin_alternative(api, sid, code);
  else api->process_key(sid, code, 0);
  RIME_STRUCT(RimeCommit, cm);
  if (api->get_commit(sid, &cm)) {
    if (cm.text) committed += cm.text;
    api->free_commit(&cm);
  }
  choices.clear();
  RIME_STRUCT(RimeContext, c);
  if (!api->get_context(sid, &c)) { check("get_context", false); return; }
  NovaUIAssembleInput base = {};
  base.page_no = page_no = c.menu.page_no;
  base.highlighted = c.menu.highlighted_candidate_index;
  base.num_candidates = base.count = c.menu.num_candidates;
  std::vector<const char*> texts;
  for (int i = 0; i < base.count; ++i) texts.push_back(c.menu.candidates[i].text);
  base.texts = texts.data();
  auto* handle = nova_ui_rime_assemble(api, sid, &base);
  const auto* view = nova_ui_content_view(handle);
  tree = view->block_count > 0;
  if (tree) {
    int label = view->alt_label_start;
    bool focus = false;
    for (int i = 0; i < view->block_count; ++i) focus |= view->blocks[i].focused;
    for (int i = 0; i < view->block_count; ++i) {
      const auto& b = view->blocks[i];
      if (focus ? b.focused : b.overview)
        for (int j = 0; j < b.alt_count; ++j) choices[label++] = b.alts[j].text;
    }
  } else {
    for (int i = 0; i < view->candidate_count; ++i) choices[i + 1] = view->candidates[i].text;
  }
  nova_ui_content_free(handle);
  api->free_context(&c);
}

static bool visible(const string& text) {
  for (auto& c : choices) if (c.second == text) return true;
  return false;
}

static void type(const string& text) {
  for (unsigned char ch : text) key(ch);
  if (!prop("nova_idle_ms").empty()) {
    api->set_property(sid, "nova_idle_fired", "1");
    key(0xffd1);  // F20：按宿主请求触发停顿刷新。
  }
}

int main(int, char** v) {
  api = rime_get_api();
  RIME_STRUCT(RimeTraits, tr);
  tr.shared_data_dir = v[1]; tr.user_data_dir = v[2]; tr.log_dir = v[3];
  tr.app_name = "rime.pairsym"; tr.min_log_level = 2;
  api->setup(&tr); api->initialize(&tr); api->join_maintenance_thread();
  sid = api->create_session();
  if (!api->select_schema(sid, "nova")) return 1;
  for (int i = 0; i < 100 && prop("nova_lm_ready") != "1"; ++i) {
    key('a'); std::this_thread::sleep_for(std::chrono::milliseconds(50)); key(0xff08);
  }
  if (prop("nova_lm_ready") != "1") { std::puts("FAIL 模型未就绪"); return 1; }

  int gen = 0;
  auto start = [&](const string& text, bool shifted = false) {
    api->clear_composition(sid); committed.clear();
    api->set_option(sid, "quanpin", True); api->set_option(sid, "zrm", False);
    api->set_property(sid, "nova_layout", "quanpin");
    api->set_property(sid, "nova_keymap_dirs", shifted ? v[5] : "");
    api->set_property(sid, "nova_hooks", v[4]);
    api->set_property(sid, "nova_plugins_gen", std::to_string(++gen).c_str());
    api->set_property(sid, "nova_lm_reset", "1");
    type(text);
  };
  auto select = [](const string& name, int label, bool click = false) {
    const string shown = choices[label];
    key(click ? label : '0' + label, click);
    check(name + " " + std::to_string(label) + " " + shown,
          !shown.empty() && committed == shown && input().empty());
  };
  constexpr int down = 0xff54, page = 0xff56, tab = 0xff09, bs = 0xff08;
  start("sou\\w");
  check("default labels", tree && choices[5] == "（搜）");
  select("default wrapped", 5);
  for (bool next : {false, true}) {
    const string name = next ? "Down PageDown" : "Down";
    start("sou\\w");
    check(name + " preview", tree && visible("（搜）"));
    key(down);
    if (next) key(page);
    check(name + " plain list", !tree && page_no == int(next) && choices.count(5));
    select(name, 5);
  }
  for (bool click : {false, true}) {
    const string name = click ? "click" : "digit";
    start("sou\\w", true);
    check(name + " labels 2..9", tree && choices.count(2) && !choices.count(1) &&
          !choices.count(10) && choices[6] == "（搜）");
    select(name, 5, click);
  }
  start("sou\\w", true); select("wrapped", 6);
  start("sou\\w", true);
  check("wrapped alternative", choices[7] == "（" + choices[2] + "）");
  select("variant", 7);
  start("sou\\w", true); key(tab);
  check("focused labels", tree && choices[8] == "（搜）" && !choices.count(10));
  select("Tab", 7);
  start("sou\\w", true); key(tab);
  check("focused alternative", choices[9] == "（" + choices[2] + "）");
  select("Tab click", 9, true);
  start("minfadian\\k");
  for (bool focused : {false, true}) {
    if (focused) key(tab);
    check(focused ? "whole word Tab" : "whole word", visible("民法") && visible("《民法典》") &&
          !visible("《民法》") && !visible("《民》"));
  }
  start("nihao\\w"); key(tab); key(page);
  check("partial page", visible("（你好）") && !choices[1].empty() &&
        !visible("（" + choices[1] + "）") && !visible("（" + choices[2] + "）"));

  std::ofstream(string(v[2]) + "/plugin_settings/pairsym.tsv") << "close_commit\ttrue\n";
  start("ni\\k"); key(tab); key(bs); key(bs);
  check("Backspace twice", input().empty());
  type("wo");
  check("new composition", !visible("《我》"));
  type("\\");
  check("no old range", committed.empty() && input() == "wo" && !visible("《我》"));
  start("minfadian\\k"); type("\\w");
  check("nested", committed.empty() && visible("（《民法典》）"));
  type("\\");
  check("preview", committed.empty() && !input().empty());
  type("\\");
  check("explicit close", committed == "（《民法典》）" && input().empty());
  api->destroy_session(sid); api->finalize();
  return failures ? 1 : 0;
}
