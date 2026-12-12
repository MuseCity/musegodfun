import { execFileSync } from "node:child_process";
import { readFileSync } from "node:fs";
import { resolve } from "node:path";
import { fileURLToPath } from "node:url";
import { API } from "typescript/unstable/sync";
import * as ts from "typescript/unstable/ast";

const cwd = fileURLToPath(new URL("../", import.meta.url));
const absolute = path => resolve(cwd, path);
const paths = execFileSync("git", ["ls-files", "-z", "--", "src", "server", "worker", "scripts",
  "contracts/src", "supabase/migrations"], { cwd, encoding: "utf8" }).split("\0");
const code = paths.filter(p => /^(src|server|worker|scripts)\/.*\.(tsx?|mjs)$/.test(p) && !/(\/test-|\.d\.ts$)/.test(p));
const lines = paths.filter(p => /^(contracts\/src\/.*\.sol|supabase\/migrations\/.*\.sql)$/.test(p));
const counts = new Map(), sections = [];
let total = 0;

function emit(path, rows) {
  const href = "../" + path;
  sections.push("## [" + path + "](" + href + ") · " + rows.length + "\n");
  for (const [line, column, tag, raw] of rows) {
    const value = raw.replace(/\s+/gu, " ").trim();
    const excerpt = value.length > 180 ? value.slice(0, 179) + "…" : value;
    const ticks = "\x60".repeat(1 + Math.max(0, ...(excerpt.match(/\x60+/g) ?? []).map(m => m.length)));
    sections.push("- [" + line + ":" + column + "](" + href + "#L" + line + ") " + tag + " " + ticks + " " + excerpt + " " + ticks);
    counts.set(tag, (counts.get(tag) ?? 0) + 1);
    total++;
  }
  sections.push("");
}

const event = /^(on|once|off|emit|dispatchEvent|addEventListener|removeEventListener|removeListener|subscribe|unsubscribe|setInterval|clearInterval|setTimeout|clearTimeout|requestAnimationFrame|useEffect|useLayoutEffect|useSyncExternalStore)$/;
const write = /^(?:set|add|clear|reset|delete|remove|save|update|append|insert|write|persist|store|upsert|patch|record|register|commit|track|apply|claim|send|post|publish|dispatch|navigate|replaceState|pushState|put|push|pop|shift|unshift|splice|sort|reverse|abort|close)(?:[A-Z_]|$)/;
const k = ts.SyntaxKind;
function analyze(source) {
  const rows = [];
  function add(node, tag, text = node.getText(source)) {
    const { line, character } = source.getLineAndCharacterOfPosition(node.getStart(source));
    rows.push([line + 1, character + 1, tag, text]);
  }
  function visit(n) {
    const kind = ts.formatSyntaxKind(n.kind);
    if (ts.isIfStatement(n)) {
      add(n, "条件", n.expression.getText(source));
      if (n.elseStatement) add(n.elseStatement, "否则", n.elseStatement.getText(source));
    } else if (ts.isConditionalExpression(n)) add(n, "三元分支");
    else if (ts.isSwitchStatement(n)) add(n, "多路条件", n.expression.getText(source));
    else if (ts.isCaseClause(n) || ts.isDefaultClause(n)) add(n, "分支", n.expression?.getText(source) ?? "default");
    else if (/^(For|ForIn|ForOf|While|Do)Statement$/.test(kind)) add(n, "循环", (n.condition ?? n.expression)?.getText(source) ?? "for (;;)");
    else if (/^(Throw|Return|Break|Continue)Statement$/.test(kind)) add(n, "跳转");
    else if (ts.isTryStatement(n)) {
      if (n.catchClause) add(n.catchClause, "异常分支");
      if (n.finallyBlock) add(n.finallyBlock, "清理");
    } else if (ts.isAwaitExpression(n) || ts.isYieldExpression(n)) add(n, "异步或让出");
    else if (ts.isBinaryExpression(n)) {
      const op = n.operatorToken.kind;
      if ([k.AmpersandAmpersandToken, k.BarBarToken, k.QuestionQuestionToken].includes(op)) add(n, "短路");
      if (ts.isAssignmentOperator(op)) add(n, "赋值");
    } else if (ts.isDeleteExpression(n) || ((ts.isPrefixUnaryExpression(n) || ts.isPostfixUnaryExpression(n))
      && [k.PlusPlusToken, k.MinusMinusToken].includes(n.operator))) add(n, "写入");
    else if (ts.isCallExpression(n)) {
      const key = n.expression.name?.text ?? n.expression.text ?? "";
      if (event.test(key)) add(n, "事件");
      else if (/^(then|catch|finally|all|allSettled|race|any|waitUntil)$/.test(key)) add(n, "异步调度");
      else if (write.test(key)) add(n, "疑似更新");
      else if (/^use(State|Reducer|Ref)$/.test(key)) add(n, "状态声明");
    } else if (ts.isJsxAttribute(n) && /^on[A-Z]/.test(n.name.getText(source))) add(n, "界面事件");
    if (n.questionDotToken) add(n.questionDotToken, "可选链", n.getText(source));
    n.forEachChild(visit);
  }
  visit(source);
  return rows.sort((a, b) => a[0] - b[0] || a[1] - b[1]);
}

const api = new API({ cwd });
try {
  const snapshot = api.updateSnapshot({ openFiles: code.map(absolute) });
  for (const path of code) {
    const file = absolute(path), program = snapshot.getDefaultProjectForFile(file)?.program;
    const source = program?.getSourceFile(file);
    if (!source || program.getSyntacticDiagnostics(file).length) throw Error("无法解析 " + path);
    emit(path, analyze(source));
  }
} finally { api.close(); }

const sol = /\b(if|else|for|while|try|catch|require|assert|revert|return|emit|delete|break|continue|function|constructor|modifier|receive|fallback|safeTransfer|safeTransferFrom|forceApprove|call)\b|[?=]|\+\+|--/;
const sql = /\b(if|elsif|else|case|when|loop|where|and|or|check|unique|raise|exception|return|perform|insert|update|delete|conflict|alter|create|drop|grant|revoke|commit|rollback)\b|:=/i;
for (const path of lines) {
  const [pattern, tag] = path.endsWith(".sol") ? [sol, "Solidity 行"] : [sql, "SQL 行"];
  const rows = [];
  readFileSync(absolute(path), "utf8").split(/\r?\n/).forEach((line, i) => {
    if (!/^\s*(\/\/|\/\*|\*|--)/.test(line) && pattern.test(line)) rows.push([i + 1, line.search(/\S/) + 1, tag, line]);
  });
  emit(path, rows);
}
console.log("# 指令与分支源码索引\n");
console.log("按当前工作区 Git 跟踪路径读取，共 " + code.length + " 个 TS、TSX、MJS 文件和 " + lines.length + " 个 Solidity、SQL 文件，合计 " + total + " 条语法线索。\n");
console.log("TypeScript AST 包含嵌套节点，调用按名称分类。合约与迁移只按行启发式匹配。片段压缩空白并截至 180 字符，行列从 1 开始。条数不代表状态数、可达路径或模型验证结论。\n");
console.log([...counts].map(([tag, n]) => tag + " " + n).join(" · ") + "\n\n" + sections.join("\n"));
