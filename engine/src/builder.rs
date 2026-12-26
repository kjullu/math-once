use crate::{FastMap as HashMap, FastSet as HashSet, fast_map, fast_map_cap, fast_set};

use crate::cbor::CborVal;
use crate::eval::*;
use crate::render::*;
use crate::symbols::*;
use crate::tokenize::*;
use crate::units::*;

#[derive(Clone, Debug)]
pub struct SymbolicCall {
    pub operation: String,
    pub arguments: Vec<Vec<String>>,
    pub tokens: Vec<String>,
}

pub fn detect_symbolic_call(tokens: &[String]) -> Option<SymbolicCall> {
    if tokens.len() < 3
        || !CAS_FUNCTIONS.contains(&tokens[0].as_str())
        || tokens[1] != "("
        || tokens.last().unwrap() != ")"
    {
        return None;
    }
    let mut depth = 0i32;
    for (idx, tok) in tokens[1..].iter().enumerate() {
        if tok == "(" {
            depth += 1;
        } else if tok == ")" {
            depth -= 1;
        }
        if depth < 0 || (depth == 0 && idx < tokens.len() - 2) {
            return None;
        }
    }
    if depth != 0 {
        return None;
    }
    Some(SymbolicCall {
        operation: tokens[0].clone(),
        arguments: split_top_level(&tokens[2..tokens.len() - 1], ","),
        tokens: tokens.to_vec(),
    })
}

pub fn symbolic_token_name(token: &str) -> &str {
    if is_quoted_unit(token) {
        quoted_unit_name(token)
    } else {
        token
    }
}

pub fn symbolic_source(tokens: &[String]) -> String {
    let norm: Vec<&str> = tokens.iter().map(|t| symbolic_token_name(t)).collect();
    let mut out = Vec::with_capacity(norm.len() + 4);
    for (idx, &tok) in norm.iter().enumerate() {
        if idx > 0
            && can_end(norm[idx - 1])
            && can_start(tok)
            && !(is_name(norm[idx - 1]) && tok == "(")
        {
            out.push("*");
        }
        out.push(tok);
    }
    out.join(" ")
}

#[derive(Clone, Debug)]
struct BuilderState {
    scope_map: HashMap<String, ScopeItem>,
    scope_order: Vec<String>,
    initial_map: HashMap<String, ScopeItem>,
    initial_order: Vec<String>,
    /// Non-built-in initial keys that are invalid or conflict with a unit name (usually empty).
    initial_invalid_names: Vec<String>,
    aliases: HashMap<String, String>,
    unloaded: HashSet<String>,
    /// Names that still hold the caller's initial value. Snapshots return the
    /// original Typst object for them, with every field it had.
    pristine: HashSet<String>,
    /// Unit names that hold a value and were moved to an alias afterwards.
    renamed: HashSet<String>,
    /// Names set (false) or removed (true) since the last `take_changes`, in order.
    changed: Vec<(String, bool)>,
}

impl BuilderState {
    fn new(initial: OrderedScope) -> Self {
        let mut st = BuilderState {
            scope_map: fast_map_cap(initial.len() + 16),
            scope_order: Vec::with_capacity(initial.len() + 16),
            initial_map: fast_map_cap(initial.len() + 2),
            initial_order: Vec::with_capacity(initial.len() + 2),
            initial_invalid_names: Vec::new(),
            aliases: fast_map(),
            unloaded: fast_set(),
            pristine: fast_set(),
            renamed: fast_set(),
            changed: Vec::new(),
        };
        st.set_initial("e".to_string(), ScopeItem::Number(std::f64::consts::E));
        st.set_initial("pi".to_string(), ScopeItem::Number(std::f64::consts::PI));
        for (k, v) in initial {
            st.set_initial(k.clone(), v);
            st.pristine.insert(k);
        }
        for name in &st.initial_order {
            if is_built_in_constant(name) {
                continue;
            }
            if let Some(item) = st.initial_map.get(name) {
                if matches!(item, ScopeItem::Invalid { .. })
                    || (resolve_unit(name).is_some() && !item.is_unloaded())
                {
                    st.initial_invalid_names.push(name.clone());
                }
            }
        }
        st
    }

    fn set_initial(&mut self, name: String, item: ScopeItem) {
        if !self.initial_map.contains_key(&name) {
            self.initial_order.push(name.clone());
        }
        self.initial_map.insert(name.clone(), item.clone());
        self.set(name, item);
    }

    /// Put back the value `name` had at the start, if it had one.
    fn restore_initial(&mut self, name: &str) {
        if let Some(item) = self.initial_map.get(name).cloned() {
            self.set(name.to_string(), item);
            self.pristine.insert(name.to_string());
        }
    }

    /// Mark a stored value as unloaded without changing the value itself.
    fn set_unloaded_value(&mut self, name: String, item: ScopeItem) {
        let pristine = self.pristine.contains(&name);
        let renamed = self.renamed.contains(&name);
        self.set(name.clone(), item);
        if pristine {
            self.pristine.insert(name.clone());
        }
        if renamed {
            self.renamed.insert(name);
        }
    }

    #[inline]
    fn get(&self, name: &str) -> Option<&ScopeItem> {
        self.scope_map.get(name)
    }

    #[inline]
    fn contains(&self, name: &str) -> bool {
        self.scope_map.contains_key(name)
    }

    fn set(&mut self, name: String, item: ScopeItem) {
        self.changed.push((name.clone(), false));
        self.pristine.remove(&name);
        self.renamed.remove(&name);
        if item.is_unloaded() {
            self.unloaded.insert(name.clone());
        } else {
            self.unloaded.remove(&name);
        }
        match &item {
            ScopeItem::UnitAlias { original } => {
                self.aliases.insert(name.clone(), original.clone());
            }
            _ => {
                self.aliases.remove(&name);
            }
        }
        if !self.scope_map.contains_key(&name) {
            self.scope_order.push(name.clone());
        }
        self.scope_map.insert(name, item);
    }

    fn remove(&mut self, name: &str) -> Option<ScopeItem> {
        let removed = self.scope_map.remove(name)?;
        self.scope_order.retain(|k| k != name);
        self.changed.push((name.to_string(), true));
        self.aliases.remove(name);
        self.unloaded.remove(name);
        self.pristine.remove(name);
        self.renamed.remove(name);
        Some(removed)
    }

    /// Extract only the variables, functions, and unit aliases referenced by `tokens`
    /// (plus transitive function-body and stored-unit dependencies). Keeps per-equation
    /// evaluation O(tokens) instead of O(total scope size).
    fn referenced_scope(&self, tokens: &[String], exclude_target: Option<&str>) -> OrderedScope {
        let mut selected: OrderedScope = Vec::new();
        let mut pending: Vec<String> = Vec::new();
        let mut extra_seen: Vec<String> = Vec::new();

        for tok in tokens {
            let quoted = is_quoted_unit(tok);
            let name = if quoted {
                quoted_unit_name(tok)
            } else {
                tok.as_str()
            };
            if exclude_target == Some(name) {
                continue;
            }
            if quoted && name == "Omega" {
                pending.push("Ω".to_string());
            }
            let Some(item) = self.scope_map.get(name) else {
                continue;
            };
            if selected.iter().any(|(k, _)| k == name) {
                continue;
            }
            selected.push((name.to_string(), item.clone()));
            collect_item_deps(item, &self.scope_map, &mut pending);
        }

        let mut idx = 0;
        while idx < pending.len() {
            let tok = pending[idx].clone();
            idx += 1;
            let quoted = is_quoted_unit(&tok);
            let name = if quoted {
                quoted_unit_name(&tok)
            } else {
                tok.as_str()
            };
            if exclude_target == Some(name) {
                continue;
            }
            if selected.iter().any(|(k, _)| k == name) || extra_seen.iter().any(|s| s == name) {
                continue;
            }
            extra_seen.push(name.to_string());
            if quoted && name == "Omega" {
                pending.push("Ω".to_string());
            }
            let Some(item) = self.scope_map.get(name) else {
                continue;
            };
            selected.push((name.to_string(), item.clone()));
            collect_item_deps(item, &self.scope_map, &mut pending);
        }
        selected
    }

    /// What the operations since the last call changed, in order: `[name, value]`,
    /// `[name]` for a name that readers cannot see (it keeps its place in the
    /// dictionary), and `[name, null, true]` for a removed one.
    fn take_changes(&mut self) -> CborVal {
        let log = std::mem::take(&mut self.changed);
        let mut out = Vec::with_capacity(log.len());
        for (index, (name, removed)) in log.iter().enumerate() {
            let text = CborVal::Text(name.clone());
            if *removed {
                out.push(CborVal::Array(vec![text, CborVal::Null, CborVal::Bool(true)]));
            } else if index > 0 && log[index - 1] == log[index] {
                continue;
            } else if let Some(value) = self.visible_value(name) {
                out.push(CborVal::Array(vec![text, value]));
            } else {
                out.push(CborVal::Array(vec![text]));
            }
        }
        CborVal::Array(out)
    }

    fn visible_value(&self, name: &str) -> Option<CborVal> {
        let item = self.scope_map.get(name)?;
        if item.is_unloaded_marker() || item.is_unit_alias() || is_built_in_constant(name) {
            return None;
        }
        let renamed = self.renamed.contains(name);
        if self.pristine.contains(name) {
            return Some(CborVal::Map(vec![
                ("__initial".to_string(), CborVal::Text(name.to_string())),
                ("unloaded".to_string(), CborVal::Bool(item.is_unloaded())),
                ("renamed".to_string(), CborVal::Bool(renamed)),
            ]));
        }
        let mut value = match item {
            ScopeItem::Int(n) => CborVal::Int(*n),
            ScopeItem::Number(n) => CborVal::Float(*n),
            ScopeItem::Decimal { text, .. } => {
                CborVal::Map(vec![("__decimal".to_string(), CborVal::Text(text.clone()))])
            }
            ScopeItem::Scalar(s) => scalar_to_cbor(s, true),
            ScopeItem::Vector(v) => vector_to_cbor(v),
            ScopeItem::Matrix(m) => matrix_to_cbor(m),
            ScopeItem::Alternatives(a) => alternatives_to_cbor(a),
            ScopeItem::Function(f) => function_to_cbor(f),
            ScopeItem::Symbolic { id, .. } => {
                CborVal::Map(vec![("__sym_ref".to_string(), CborVal::Int(*id as i64))])
            }
            ScopeItem::Invalid { .. }
            | ScopeItem::UnloadedMarker { .. }
            | ScopeItem::UnitAlias { .. } => return None,
        };
        if renamed {
            if let CborVal::Map(fields) = &mut value {
                fields.push(("renamed-unit".to_string(), CborVal::Bool(true)));
            }
        }
        Some(value)
    }

    /// Build scope for CAS evaluation in Typst (preserving insertion order!).
    fn cas_scope_cbor(&self) -> CborVal {
        let mut map = Vec::with_capacity(self.scope_order.len());
        for name in &self.scope_order {
            let Some(item) = self.scope_map.get(name) else {
                continue;
            };
            match item {
                ScopeItem::Int(n) => map.push((name.clone(), CborVal::Int(*n))),
                ScopeItem::Number(n) | ScopeItem::Decimal { value: n, .. } => {
                    map.push((name.clone(), CborVal::Float(*n)))
                }
                ScopeItem::Scalar(s) => map.push((name.clone(), scalar_to_cbor(s, true))),
                ScopeItem::Symbolic { id, .. } => {
                    map.push((
                        name.clone(),
                        CborVal::Map(vec![("__sym_ref".to_string(), CborVal::Int(*id as i64))]),
                    ));
                }
                _ => {}
            }
        }
        CborVal::Map(map)
    }

    /// Validate user-supplied initial values first (matching `referenced-scope` + `normalize-scope`).
    fn validate_initial_values(&self, tokens: &[String]) -> Result<(), String> {
        for name in &self.initial_invalid_names {
            if let Some(item) = self.scope_map.get(name) {
                if let ScopeItem::Invalid { name: bad } = item {
                    if resolve_unit(name).is_some() {
                        return Err(format!(
                            "`{}` is a unit name and cannot be used as a variable",
                            name
                        ));
                    }
                    return Err(format!(
                        "scope `{}` must be a number or calculate result",
                        bad
                    ));
                }
                if !item.is_unloaded()
                    && !item.is_unit_alias()
                    && !item.is_function()
                    && !item.is_symbolic()
                    && resolve_unit(name).is_some()
                {
                    return Err(format!(
                        "`{}` is a unit name and cannot be used as a variable",
                        name
                    ));
                }
            }
        }
        for tok in tokens {
            let name = if is_quoted_unit(tok) {
                quoted_unit_name(tok)
            } else {
                tok.as_str()
            };
            if let Some(ScopeItem::Invalid { name: bad }) = self.scope_map.get(name) {
                if !self.aliases.contains_key(name) {
                    return Err(format!(
                        "scope `{}` must be a number or calculate result",
                        bad
                    ));
                }
            }
        }
        Ok(())
    }
}

fn collect_item_deps(
    item: &ScopeItem,
    scope_map: &HashMap<String, ScopeItem>,
    pending: &mut Vec<String>,
) {
    match item {
        ScopeItem::Function(f) => {
            pending.extend(f.body_tokens.iter().cloned());
        }
        ScopeItem::UnitAlias { original } => {
            pending.push(original.clone());
        }
        ScopeItem::Scalar(s) => {
            push_unit_dependencies(s, scope_map, pending);
        }
        ScopeItem::Vector(v) => {
            for comp in &v.components {
                push_unit_dependencies(comp, scope_map, pending);
            }
        }
        ScopeItem::Matrix(m) => {
            for row in &m.rows {
                for cell in row {
                    push_unit_dependencies(cell, scope_map, pending);
                }
            }
        }
        _ => {}
    }
}

fn push_unit_dependencies(
    scalar: &ScalarResult,
    scope_map: &HashMap<String, ScopeItem>,
    pending: &mut Vec<String>,
) {
    let Some(unit_str) = scalar.unit_source.as_deref().or(scalar.unit.as_deref()) else {
        return;
    };
    if is_name(unit_str) {
        if scope_map.contains_key(unit_str) {
            pending.push(unit_str.to_string());
        }
        return;
    }
    if let Ok(utoks) = tokenize(unit_str) {
        for ut in utoks {
            if is_name(&ut) || is_quoted_unit(&ut) {
                pending.push(ut);
            }
        }
    }
}

pub fn parse_precision_cbor(val: &CborVal) -> Precision {
    match val {
        CborVal::Int(d) => Precision::Fixed(*d),
        CborVal::Text(s) if s == "auto" => Precision::AutoDecimal,
        CborVal::Map(_) => match val.get("significant") {
            Some(CborVal::Int(s)) => Precision::SignificantFixed(*s),
            _ => Precision::SignificantAuto,
        },
        _ => Precision::Fixed(4),
    }
}

pub fn parse_approx_cbor(val: Option<&CborVal>) -> ApproxMode {
    match val {
        Some(CborVal::Bool(true)) => ApproxMode::True,
        Some(CborVal::Text(s)) if s == "auto" => ApproxMode::Auto,
        _ => ApproxMode::False,
    }
}

pub fn parse_unit_input_cbor(val: Option<&CborVal>) -> UnitInput {
    let Some(v) = val else {
        return UnitInput::None;
    };
    if v.is_null() {
        return UnitInput::None;
    }
    if let Some(text) = v.get("text").and_then(|x| x.as_str()) {
        let is_math = v.get("is_math").and_then(|x| x.as_bool()).unwrap_or(false);
        UnitInput::Source {
            text: text.to_string(),
            is_math,
        }
    } else if let Some(s) = v.as_str() {
        UnitInput::Source {
            text: s.to_string(),
            is_math: false,
        }
    } else {
        UnitInput::None
    }
}

pub fn parse_size_input_cbor(val: Option<&CborVal>) -> SizeInput {
    let Some(v) = val else {
        return SizeInput::None;
    };
    if v.is_null() {
        return SizeInput::None;
    }
    if let Some(n) = v.as_f64() {
        return SizeInput::Number(n);
    }
    if let Some(message) = v.get("error").and_then(|x| x.as_str()) {
        return SizeInput::Invalid(message.to_string());
    }
    if let Some(text) = v.get("text").and_then(|x| x.as_str()) {
        let is_math = v.get("is_math").and_then(|x| x.as_bool()).unwrap_or(false);
        return SizeInput::Source {
            text: text.to_string(),
            is_math,
        };
    }
    SizeInput::None
}

// A scalar, vector or matrix stored under a unit name keeps its value, and so does
// a function whose body is a vector or matrix.
fn mark_unloaded_value(item: ScopeItem) -> Option<ScopeItem> {
    match item {
        ScopeItem::Scalar(mut s) => {
            s.unloaded = true;
            Some(ScopeItem::Scalar(s))
        }
        ScopeItem::Vector(mut v) => {
            v.unloaded = true;
            Some(ScopeItem::Vector(v))
        }
        ScopeItem::Matrix(mut m) => {
            m.unloaded = true;
            Some(ScopeItem::Matrix(m))
        }
        ScopeItem::Function(mut f) if f.vector || f.matrix => {
            f.unloaded = true;
            Some(ScopeItem::Function(f))
        }
        _ => None,
    }
}

fn hard_err_result(msg: String) -> CborVal {
    CborVal::Map(vec![
        ("hard".to_string(), CborVal::Bool(true)),
        ("error".to_string(), CborVal::Text(msg)),
    ])
}

fn soft_err_result(msg: String) -> CborVal {
    CborVal::Map(vec![
        ("hard".to_string(), CborVal::Bool(false)),
        ("error".to_string(), CborVal::Text(msg)),
    ])
}

fn ok_math_result(math: String) -> CborVal {
    CborVal::Text(math)
}

fn ok_noop_result() -> CborVal {
    CborVal::Null
}

#[inline]
fn op_kind(op: &CborVal) -> &str {
    if let Some(arr) = op.as_array() {
        arr.first().and_then(|v| v.as_str()).unwrap_or("")
    } else {
        op.get("kind").and_then(|v| v.as_str()).unwrap_or("")
    }
}

/// Whether an equation op stores a result with `:=`. In math input the sign is
/// `≔` until the source is decoded.
fn is_stored_assignment(op: &CborVal) -> bool {
    let field = |i: usize| op.as_array().and_then(|arr| arr.get(i));
    let source = field(1).and_then(|v| v.as_str()).unwrap_or("");
    let is_math = field(2).and_then(|v| v.as_bool()).unwrap_or(false);
    let decoded = if is_math {
        decode_math_ast(source, true).unwrap_or_default()
    } else {
        source.trim().to_string()
    };
    match_assignment(&decoded).map_or(false, |(_, _, sign, _)| sign == ":=")
}

pub fn run_eval_batch(req: &CborVal) -> CborVal {
    let ops = req
        .get("ops")
        .and_then(|v| v.as_array())
        .unwrap_or(&[]);
    let trace = req.get("trace").and_then(|v| v.as_bool()).unwrap_or(false);
    let cas_results = req.get("cas_results");

    // Like Typst's `state(key, init)`, the operations are replayed from the initial
    // state of the builder that asks. After a full `reset()` (`allow_init` false),
    // every builder starts from an empty state.
    let allow_init = req
        .get("allow_init")
        .and_then(|v| v.as_bool())
        .unwrap_or(true);
    let chosen_init = req
        .get("default_init")
        .filter(|init| allow_init && !init.is_null());

    let initial_scope = chosen_init.map(scope_from_cbor).unwrap_or_default();
    let mut state = BuilderState::new(initial_scope);
    let mut results: Vec<CborVal> = Vec::with_capacity(ops.len());
    // With `trace`, the changes before the first operation and after each one.
    let mut changes: Vec<CborVal> = Vec::new();
    // Reading a Typst state runs every update under its key, so an assignment that
    // panics from this initial state stops the document even when another builder
    // with the same key wrote it.
    let mut fatal: Option<CborVal> = None;

    if trace {
        changes.push(state.take_changes());
    }

    for (op_idx, op) in ops.iter().enumerate() {
        let kind = op_kind(op);
        match kind {
            "reset" => {
                let removed = std::mem::take(&mut state.scope_order);
                let initial = BuilderState::new(Vec::new());
                state = BuilderState {
                    changed: removed.into_iter().map(|name| (name, true)).collect(),
                    ..initial
                };
                results.push(ok_noop_result());
            }
            "reset-variables" => {
                let selected: Vec<String> = op
                    .get("names")
                    .and_then(|v| v.as_array())
                    .map(|a| {
                        a.iter()
                            .filter_map(|x| x.as_str().map(|s| s.to_string()))
                            .collect()
                    })
                    .unwrap_or_default();
                let alias_originals: HashSet<String> = state.aliases.values().cloned().collect();
                let targets: Vec<String> = if selected.is_empty() {
                    state.scope_order.clone()
                } else {
                    selected.clone()
                };
                for name in targets {
                    let item = state.get(&name).cloned();
                    if item.is_none() || item.as_ref().unwrap().is_stored_variable() {
                        if let Some(ref it) = item {
                            if it.is_unloaded() {
                                let renamed_unit = alias_originals.contains(&name);
                                state.set(
                                    name.clone(),
                                    ScopeItem::UnloadedMarker { renamed_unit },
                                );
                            } else {
                                state.remove(&name);
                            }
                        }
                        if !state.contains(&name) {
                            state.restore_initial(&name);
                        }
                    }
                }
                if selected.is_empty() {
                    let init_names = state.initial_order.clone();
                    for name in init_names {
                        if !state.contains(&name) {
                            state.restore_initial(&name);
                        }
                    }
                }
                results.push(ok_noop_result());
            }
            "reset-functions" => {
                let selected: Vec<String> = op
                    .get("names")
                    .and_then(|v| v.as_array())
                    .map(|a| {
                        a.iter()
                            .filter_map(|x| x.as_str().map(|s| s.to_string()))
                            .collect()
                    })
                    .unwrap_or_default();
                let current_keys: Vec<String> = state
                    .scope_order
                    .iter()
                    .filter(|k| state.get(k).map_or(false, |v| v.is_function()))
                    .cloned()
                    .collect();
                for name in current_keys {
                    if selected.is_empty() || selected.iter().any(|s| s == &name) {
                        state.remove(&name);
                        state.restore_initial(&name);
                    }
                }
                results.push(ok_noop_result());
            }
            "restore-units" => {
                let selected: Vec<String> = op
                    .get("names")
                    .and_then(|v| v.as_array())
                    .map(|a| {
                        a.iter()
                            .filter_map(|x| x.as_str().map(|s| s.to_string()))
                            .collect()
                    })
                    .unwrap_or_default();
                let alias_originals: HashSet<String> = state.aliases.values().cloned().collect();
                let current: Vec<String> = state
                    .scope_order
                    .iter()
                    .filter(|k| state.unloaded.contains(*k))
                    .cloned()
                    .collect();
                for name in current {
                    if !alias_originals.contains(&name)
                        && (selected.is_empty() || selected.iter().any(|s| s == &name))
                    {
                        if let Some(cval) = built_in_constant_value(&name) {
                            state.set(name, ScopeItem::Number(cval));
                        } else {
                            state.remove(&name);
                        }
                    }
                }
                results.push(ok_noop_result());
            }
            "reset-unit-aliases" => {
                let selected: Vec<String> = op
                    .get("names")
                    .and_then(|v| v.as_array())
                    .map(|a| {
                        a.iter()
                            .filter_map(|x| x.as_str().map(|s| s.to_string()))
                            .collect()
                    })
                    .unwrap_or_default();
                let mut originals: HashSet<String> = fast_set();
                if selected.is_empty() {
                    for orig in state.aliases.values() {
                        originals.insert(orig.clone());
                    }
                } else {
                    let alias_vals: HashSet<String> = state.aliases.values().cloned().collect();
                    for name in &selected {
                        if let Some(orig) = state.aliases.get(name) {
                            originals.insert(orig.clone());
                        } else if alias_vals.contains(name) {
                            originals.insert(name.clone());
                        }
                    }
                }
                let to_remove: Vec<String> = state
                    .scope_order
                    .iter()
                    .filter(|name| {
                        originals.contains(*name)
                            || state
                                .aliases
                                .get(*name)
                                .map_or(false, |o| originals.contains(o))
                    })
                    .cloned()
                    .collect();
                for name in to_remove {
                    state.remove(&name);
                }
                results.push(ok_noop_result());
            }
            "unload" => {
                let selected: Vec<String> = op
                    .get("names")
                    .and_then(|v| v.as_array())
                    .map(|a| {
                        a.iter()
                            .filter_map(|x| x.as_str().map(|s| s.to_string()))
                            .collect()
                    })
                    .unwrap_or_default();
                for name in selected {
                    if is_built_in_constant(&name) {
                        state.set(
                            name,
                            ScopeItem::UnloadedMarker {
                                renamed_unit: false,
                            },
                        );
                    } else if resolve_unit(&name).is_none() {
                        continue;
                    } else if let Some(existing) = state.get(&name).cloned() {
                        // Both unload and rename-unit can revisit a name that now holds a value.
                        if let Some(value) = mark_unloaded_value(existing) {
                            state.set_unloaded_value(name, value);
                        } else {
                            state.set(
                                name,
                                ScopeItem::UnloadedMarker {
                                    renamed_unit: false,
                                },
                            );
                        }
                    } else {
                        state.set(
                            name,
                            ScopeItem::UnloadedMarker {
                                renamed_unit: false,
                            },
                        );
                    }
                }
                results.push(ok_noop_result());
            }
            "rename-unit" => {
                let from = op.get("from").and_then(|v| v.as_str()).unwrap_or("");
                let to = op.get("to").and_then(|v| v.as_str()).unwrap_or("");
                let original = state
                    .aliases
                    .get(from)
                    .map(|s| s.as_str())
                    .unwrap_or(from)
                    .to_string();
                let source_is_unloaded =
                    state.unloaded.contains(from) && !state.aliases.contains_key(from);
                let dest_is_unloaded = state
                    .get(to)
                    .map_or(false, |it| it.is_unloaded_marker());
                let err = if from == to {
                    Some("source and destination must differ".to_string())
                } else if resolve_unit(&original).is_none() || source_is_unloaded {
                    Some(format!("`{}` is not an active unit or alias", from))
                } else if (resolve_unit(to).is_some() || state.aliases.contains_key(to))
                    && !dest_is_unloaded
                {
                    Some(format!("destination `{}` is already a unit or alias", to))
                } else if let Some(existing_to) = state.get(to) {
                    if !existing_to.is_unloaded_marker() && !existing_to.is_unit_alias() {
                        Some(format!("destination `{}` is already a stored variable", to))
                    } else {
                        None
                    }
                } else {
                    None
                };
                if let Some(msg) = err {
                    results.push(soft_err_result(msg));
                } else {
                    if state.aliases.contains_key(from) {
                        state.remove(from);
                    }
                    if let Some(value) = state.get(&original).cloned().and_then(mark_unloaded_value) {
                        state.set_unloaded_value(original.clone(), value);
                        state.renamed.insert(original.clone());
                    } else {
                        state.set(
                            original.clone(),
                            ScopeItem::UnloadedMarker { renamed_unit: true },
                        );
                    }
                    state.set(to.to_string(), ScopeItem::UnitAlias { original });
                    results.push(ok_noop_result());
                }
            }
            "eq" => {
                match process_eq_op(op_idx, op, &mut state, cas_results) {
                    EqStep::Done(res) => {
                        let is_hard = res.get("hard").and_then(|v| v.as_bool()) == Some(true);
                        if fatal.is_none() && is_hard && is_stored_assignment(op) {
                            fatal = res.get("error").cloned();
                        }
                        results.push(res)
                    }
                    EqStep::NeedCas(pause_payload) => return pause_payload,
                }
            }
            _ => results.push(ok_noop_result()),
        }

        if trace {
            changes.push(state.take_changes());
        } else {
            state.changed.clear();
        }
    }

    CborVal::Map(vec![
        ("results".to_string(), CborVal::Array(results)),
        ("changes".to_string(), CborVal::Array(changes)),
        ("fatal".to_string(), fatal.unwrap_or(CborVal::Null)),
    ])
}

enum EqStep {
    Done(CborVal),
    NeedCas(CborVal),
}

fn process_eq_op(
    op_idx: usize,
    op: &CborVal,
    state: &mut BuilderState,
    cas_results: Option<&CborVal>,
) -> EqStep {
    let (
        raw_source,
        is_math,
        precision,
        unit,
        size,
        block,
        show_result,
        show_substitution,
        show_unit,
        result_only,
        strict_units,
        substitute_constants,
        approx,
    ) = if let Some(arr) = op.as_array() {
        let flags = arr.get(6).and_then(|v| v.as_i64()).unwrap_or(15);
        (
            arr.get(1).and_then(|v| v.as_str()).unwrap_or(""),
            arr.get(2).and_then(|v| v.as_bool()).unwrap_or(false),
            arr.get(3)
                .map(parse_precision_cbor)
                .unwrap_or(Precision::Fixed(4)),
            parse_unit_input_cbor(arr.get(4)),
            parse_size_input_cbor(arr.get(5)),
            (flags & 1) != 0,
            (flags & 2) != 0,
            (flags & 4) != 0,
            (flags & 8) != 0,
            (flags & 16) != 0,
            (flags & 32) != 0,
            (flags & 64) != 0,
            parse_approx_cbor(arr.get(7)),
        )
    } else {
        (
            op.get("source").and_then(|v| v.as_str()).unwrap_or(""),
            op.get("is_math").and_then(|v| v.as_bool()).unwrap_or(false),
            op.get("precision")
                .map(parse_precision_cbor)
                .unwrap_or(Precision::Fixed(4)),
            parse_unit_input_cbor(op.get("unit")),
            parse_size_input_cbor(op.get("size")),
            op.get("block").and_then(|v| v.as_bool()).unwrap_or(true),
            op.get("show_result").and_then(|v| v.as_bool()).unwrap_or(true),
            op.get("show_substitution")
                .and_then(|v| v.as_bool())
                .unwrap_or(true),
            op.get("show_unit").and_then(|v| v.as_bool()).unwrap_or(true),
            op.get("result_only")
                .and_then(|v| v.as_bool())
                .unwrap_or(false),
            op.get("strict_units")
                .and_then(|v| v.as_bool())
                .unwrap_or(false),
            op.get("substitute_constants")
                .and_then(|v| v.as_bool())
                .unwrap_or(false),
            parse_approx_cbor(op.get("approx")),
        )
    };
    let source = if is_math {
        match decode_math_ast(raw_source, true) {
            Ok(s) => s,
            Err(e) => return EqStep::Done(hard_err_result(format!("math-once calculate: {}", e))),
        }
    } else {
        raw_source.trim().to_string()
    };

    let assignment = match_assignment(&source);
    let stores_result = assignment
        .as_ref()
        .map_or(false, |(_, _, aop, _)| *aop == ":=");
    let calculated_assignment = assignment
        .as_ref()
        .map_or(false, |(_, _, aop, _)| *aop == "=");
    let parsed_function = if assignment.is_none() {
        match parse_function_definition(&source) {
            Ok(f) => f,
            Err(e) => return EqStep::Done(hard_err_result(format!("math-once calculate: {}", e))),
        }
    } else {
        None
    };

    let name: Option<String> = assignment.as_ref().map(|(n, _, _, _)| n.clone());
    let expression: &str = match &assignment {
        None => &source,
        Some((_, _, _, rhs)) => rhs.as_str(),
    };

    let raw_tokens: Vec<String> = match tokenize(expression) {
        Ok(t) => t,
        Err(e) => return EqStep::Done(hard_err_result(format!("math-once calculate: {}", e))),
    };
    let display_only = assignment.is_none() && raw_tokens.iter().any(|t| t == "=");

    // Written slice (before top-level `to` or `=`) — borrowed directly without cloning!
    let written_end: usize = if display_only {
        raw_tokens.len()
    } else {
        let mut end = raw_tokens.len();
        let mut depth = 0i32;
        for (idx, tok) in raw_tokens.iter().enumerate() {
            if tok == "(" {
                depth += 1;
            } else if tok == ")" {
                depth -= 1;
            }
            if matches!(tok.as_str(), "to" | "=") && depth == 0 {
                end = idx;
                break;
            }
        }
        end
    };
    let tokens: &[String] = &raw_tokens[..written_end];

    let symbolic = detect_symbolic_call(&raw_tokens);
    let has_absolute_bars = raw_tokens.iter().any(|t| t == "|");
    let abs_owned: Vec<String>;
    let abs_changed: bool;
    let evaluation_tokens: &[String] = if has_absolute_bars {
        if let Some(ae) = absolute_value_tokens(&raw_tokens) {
            abs_owned = ae;
            abs_changed = true;
            &abs_owned
        } else {
            abs_changed = false;
            &raw_tokens
        }
    } else {
        abs_changed = false;
        &raw_tokens
    };

    let mut cas_call = if display_only {
        None
    } else if !abs_changed {
        symbolic
    } else {
        detect_symbolic_call(&evaluation_tokens)
    };

    let has_paired_sign = evaluation_tokens
        .iter()
        .any(|t| matches!(t.as_str(), "±" | "∓"));
    let has_display_symbol = evaluation_tokens.iter().any(|t| is_display_only_token(t));
    let requests_result = stores_result
        || result_only
        || !matches!(unit, UnitInput::None)
        || !matches!(size, SizeInput::None);
    // An equation that ends in a typed result is shown as written.
    let written_result = assignment.is_some()
        && !requests_result
        && evaluation_tokens.iter().any(|t| t == "=")
        && has_written_result(evaluation_tokens);
    // `%` is common in equations that are only meant to be read, such as
    // `R = 100 ohm ± 5 %`. Without a requested result or unit, one that cannot
    // be calculated is shown as written instead of as an error.
    let shown_as_written = !requests_result
        && !display_only
        && tokens.len() == raw_tokens.len()
        && evaluation_tokens
            .iter()
            .any(|t| matches!(t.as_str(), "%" | "‰" | "\"%\"" | "\"‰\""));

    // 1. Function definition
    if let Some(pf) = parsed_function {
        if result_only {
            return EqStep::Done(soft_err_result(
                "a function definition has no calculated result to show by itself".to_string(),
            ));
        }
        let fn_unloaded = state.unloaded.contains(&pf.name);
        let reserved = state.aliases.contains_key(&pf.name)
            || (is_built_in_constant(&pf.name) && !fn_unloaded)
            || (resolve_unit(&pf.name).is_some() && !fn_unloaded);
        if reserved {
            return EqStep::Done(soft_err_result(format!(
                "`{}` is a reserved unit or constant name and cannot be used as a function",
                pf.name
            )));
        }
        state.set(pf.name.clone(), ScopeItem::Function(pf));
        let rendered_toks = tokenize(&source.replace(":=", "=")).unwrap_or_default();
        let fn_scope = state.referenced_scope(&rendered_toks, None);
        return EqStep::Done(ok_math_result(render_tokens_to_math(
            &rendered_toks,
            &fn_scope,
            &state.aliases,
        )));
    }

    let assignment_is_unloaded = stores_result
        && name
            .as_ref()
            .map_or(false, |n| state.unloaded.contains(n));
    let illegal_assignment = stores_result
        && name.as_ref().map_or(false, |n| {
            resolve_unit(n).is_some()
                || state.aliases.contains_key(n)
                || is_built_in_constant(n)
        })
        && !assignment_is_unloaded;
    let reserved_name_kind = if name.as_ref().map_or(false, |n| is_built_in_constant(n)) {
        "a built-in constant"
    } else {
        "a unit name"
    };

    if has_paired_sign && stores_result && !illegal_assignment {
        return EqStep::Done(soft_err_result(
            "plus/minus expressions have two paired results and cannot be stored as one value"
                .to_string(),
        ));
    }

    if has_display_symbol || written_result {
        if illegal_assignment {
            return EqStep::Done(soft_err_result(format!(
                "`{}` is {} and cannot be used as a variable",
                name.as_deref().unwrap_or(""),
                reserved_name_kind
            )));
        } else if stores_result {
            return EqStep::Done(soft_err_result(
                "display-only mathematical symbols cannot be stored as one numeric value"
                    .to_string(),
            ));
        } else if result_only {
            return EqStep::Done(soft_err_result(
                "a display-only expression has no calculated result to show by itself".to_string(),
            ));
        } else {
            let visible_owned: Vec<String>;
            let visible_toks: &[String] = if calculated_assignment {
                match tokenize(&source) {
                    Ok(v) => {
                        visible_owned = v;
                        &visible_owned
                    }
                    Err(_) => tokens,
                }
            } else {
                tokens
            };
            let vis_scope = state.referenced_scope(visible_toks, None);
            return EqStep::Done(ok_math_result(render_tokens_to_math(
                visible_toks,
                &vis_scope,
                &state.aliases,
            )));
        }
    }

    // Check if a stored user function shadows the CAS operation name. For a stored
    // result, the wrapper decides from the state of the builder that wrote it.
    if let Some(ref cc) = cas_call {
        let shadowed = state.get(&cc.operation).map_or(false, |item| item.is_function());
        let answer = cas_results.and_then(|m| m.get(&op_idx.to_string()));
        let skip = answer.and_then(|a| a.get("skip")).is_some();
        if skip || (shadowed && !stores_result) {
            cas_call = None;
        } else if shadowed && answer.is_none() {
            return EqStep::NeedCas(CborVal::Map(vec![(
                "need_cas".to_string(),
                CborVal::Map(vec![
                    ("op_index".to_string(), CborVal::Int(op_idx as i64)),
                    ("stores_result".to_string(), CborVal::Bool(true)),
                    ("shadowed".to_string(), CborVal::Bool(true)),
                ]),
            )]));
        }
    }

    // 2. Symbolic CAS call (delegated back to Typst typcas via pause/resume!)
    if let Some(cc) = cas_call {
        let illegal_sym_assign = stores_result
            && name.as_ref().map_or(false, |n| {
                state.aliases.contains_key(n) || is_built_in_constant(n)
            });
        if illegal_sym_assign {
            return EqStep::Done(soft_err_result(format!(
                "`{}` is {} and cannot be used as a variable",
                name.as_deref().unwrap_or(""),
                reserved_name_kind
            )));
        }
        if !matches!(unit, UnitInput::None) || !matches!(size, SizeInput::None) {
            return EqStep::Done(soft_err_result(
                "symbolic calculations do not accept unit or size".to_string(),
            ));
        }
        let op_key = op_idx.to_string();
        if let Some(cas_entry) = cas_results.and_then(|m| m.get(&op_key)) {
            let ok = cas_entry.get("ok").and_then(|v| v.as_bool()).unwrap_or(false);
            if !ok {
                let err = cas_entry
                    .get("error")
                    .and_then(|v| v.as_str())
                    .unwrap_or("CAS error")
                    .to_string();
                return EqStep::Done(soft_err_result(err));
            }
            if stores_result {
                if let Some(ref n) = name {
                    let sym_id = cas_entry
                        .get("id")
                        .and_then(|v| v.as_i64())
                        .unwrap_or(0) as usize;
                    let is_expr = cas_entry
                        .get("is_expr")
                        .and_then(|v| v.as_bool())
                        .unwrap_or(true);
                    state.set(
                        n.clone(),
                        ScopeItem::Symbolic {
                            id: sym_id,
                            is_expression: is_expr,
                        },
                    );
                }
            }
            return EqStep::Done(CborVal::Map(vec![
                ("cas".to_string(), CborVal::Int(op_idx as i64)),
            ]));
        } else {
            // Pause batch and ask Typst to evaluate this CAS operation against `typcas`.
            let cas_local = state.referenced_scope(&evaluation_tokens, None);
            let written_math = render_tokens_to_math(&evaluation_tokens, &cas_local, &state.aliases);
            let name_math = name.as_ref().map(|n| {
                let ns = vec![(n.clone(), ScopeItem::Number(0.0))];
                render_tokens_to_math(&[n.clone()], &ns, &state.aliases)
            });
            let arg_arr = CborVal::Array(
                cc.arguments
                    .iter()
                    .map(|a| CborVal::Array(a.iter().map(|t| CborVal::Text(t.clone())).collect()))
                    .collect(),
            );
            let tok_arr = CborVal::Array(
                cc.tokens
                    .iter()
                    .map(|t| CborVal::Text(t.clone()))
                    .collect(),
            );
            return EqStep::NeedCas(CborVal::Map(vec![(
                "need_cas".to_string(),
                CborVal::Map(vec![
                    ("op_index".to_string(), CborVal::Int(op_idx as i64)),
                    ("operation".to_string(), CborVal::Text(cc.operation)),
                    ("arguments".to_string(), arg_arr),
                    ("tokens".to_string(), tok_arr),
                    ("source".to_string(), CborVal::Text(symbolic_source(&cc.tokens))),
                    (
                        "name".to_string(),
                        match name {
                            None => CborVal::Null,
                            Some(n) => CborVal::Text(n),
                        },
                    ),
                    ("stores_result".to_string(), CborVal::Bool(stores_result)),
                    ("shadowed".to_string(), CborVal::Bool(false)),
                    ("show_result".to_string(), CborVal::Bool(show_result)),
                    ("result_only".to_string(), CborVal::Bool(result_only)),
                    ("block".to_string(), CborVal::Bool(block)),
                    ("written_math".to_string(), CborVal::Text(written_math)),
                    (
                        "name_math".to_string(),
                        match name_math {
                            None => CborVal::Null,
                            Some(nm) => CborVal::Text(nm),
                        },
                    ),
                    ("scope".to_string(), state.cas_scope_cbor()),
                ]),
            )]));
        }
    }

    // 3. Normal numeric / structure evaluation — extract only the referenced local scope (O(tokens))!
    let local_scope = state.referenced_scope(evaluation_tokens, None);
    let calc_owned: Vec<String>;
    let (calc_tokens, fn_expanded, fn_error): (&[String], bool, Option<String>) = if display_only
        || !local_scope.iter().any(|(_, it)| it.is_function())
    {
        (evaluation_tokens, false, None)
    } else {
        match expand_function_calls(evaluation_tokens, &local_scope, &[], 0) {
            Ok((ct, changed)) => {
                calc_owned = ct;
                (&calc_owned, changed, None)
            }
            Err(e) => (tokens, false, Some(e)),
        }
    };
    let missing = if display_only {
        Vec::new()
    } else {
        missing_variables(tokens, &local_scope, &state.unloaded, &state.aliases)
    };
    let evaluates =
        !(illegal_assignment || display_only || !missing.is_empty() || fn_error.is_some());

    let mut eval_res: Option<Result<EvalOutcome, String>> = None;
    if evaluates {
        if let Err(hard_msg) = state.validate_initial_values(&calc_tokens) {
            return EqStep::Done(hard_err_result(format!(
                "math-once calculate: {}",
                hard_msg
            )));
        }
        // Build evaluation scope matching stored-entry target removal rule (`math-once.typ:6511-6514`)
        let exclude_target: Option<&str> = if stores_result {
            name.as_deref().filter(|n| {
                let preserve_target = state.initial_map.contains_key(*n);
                !preserve_target
                    && !calc_tokens.iter().any(|t| {
                        t == n || (is_quoted_unit(t) && quoted_unit_name(t) == *n)
                    })
            })
        } else {
            None
        };
        let eval_scope_owned;
        let eval_scope: &OrderedScope = if let Some(excl) = exclude_target {
            if scope_contains(&local_scope, excl) {
                let mut sc = local_scope.clone();
                scope_remove(&mut sc, excl);
                eval_scope_owned = sc;
                &eval_scope_owned
            } else {
                &local_scope
            }
        } else {
            &local_scope
        };
        // Vectors and matrices can fail before their unit is read.
        if let UnitInput::Source { text, is_math: true } = &unit {
            if let Err(message) = decode_math_ast(text, true) {
                return EqStep::Done(hard_err_result(format!("math-once calculate: {}", message)));
            }
        }
        let outcome = calculate_expanded(
            &calc_tokens,
            precision,
            eval_scope,
            &unit,
            &size,
            block,
            &state.unloaded,
            &state.aliases,
            strict_units,
            false,
            approx,
        );
        // Detect hard scope errors (`scope ... must be a number...` or `... is a unit name and cannot be used as a variable`)
        if let Err(ref msg) = outcome {
            let (msg, hard) = split_hard_error(msg);
            if hard
                || msg.starts_with("scope `")
                || msg.ends_with("is a unit name and cannot be used as a variable")
            {
                return EqStep::Done(hard_err_result(format!("math-once calculate: {}", msg)));
            }
        }
        eval_res = Some(outcome);
    }

    let calc_error = eval_res
        .as_ref()
        .and_then(|r| r.as_ref().err().cloned());
    let unresolved_absolute = has_absolute_bars
        && (!missing.is_empty() || fn_error.is_some() || calc_error.is_some());

    if illegal_assignment {
        EqStep::Done(soft_err_result(format!(
            "`{}` is {} and cannot be used as a variable",
            name.as_deref().unwrap_or(""),
            reserved_name_kind
        )))
    } else if unresolved_absolute && stores_result {
        EqStep::Done(soft_err_result(
            "a non-numeric absolute-value expression cannot be stored as one value".to_string(),
        ))
    } else if unresolved_absolute {
        let visible_owned: Vec<String>;
        let visible_toks: &[String] = if calculated_assignment {
            match tokenize(&source) {
                Ok(v) => {
                    visible_owned = v;
                    &visible_owned
                }
                Err(_) => tokens,
            }
        } else {
            tokens
        };
        let vis_scope = state.referenced_scope(visible_toks, None);
        EqStep::Done(ok_math_result(render_tokens_to_math(
            visible_toks,
            &vis_scope,
            &state.aliases,
        )))
    } else if !missing.is_empty() && stores_result {
        EqStep::Done(soft_err_result(format!("`{}` is not set", missing[0])))
    } else if !missing.is_empty() && result_only {
        EqStep::Done(soft_err_result(format!(
            "`{}` is not set, so there is no result to show",
            missing[0]
        )))
    } else if !missing.is_empty() && (calculated_assignment || has_paired_sign || shown_as_written) {
        let visible_owned: Vec<String>;
        let visible_toks: &[String] = match tokenize(&source) {
            Ok(v) => {
                visible_owned = v;
                &visible_owned
            }
            Err(_) => tokens,
        };
        let vis_scope = state.referenced_scope(visible_toks, None);
        EqStep::Done(ok_math_result(render_tokens_to_math(
            visible_toks,
            &vis_scope,
            &state.aliases,
        )))
    } else if !missing.is_empty() {
        EqStep::Done(soft_err_result(format!("`{}` is not set", missing[0])))
    } else if shown_as_written && (fn_error.is_some() || calc_error.is_some()) {
        let visible_owned: Vec<String>;
        let visible_toks: &[String] = match tokenize(&source) {
            Ok(v) => {
                visible_owned = v;
                &visible_owned
            }
            Err(_) => tokens,
        };
        let vis_scope = state.referenced_scope(visible_toks, None);
        EqStep::Done(ok_math_result(render_tokens_to_math(
            visible_toks,
            &vis_scope,
            &state.aliases,
        )))
    } else if let Some(fe) = fn_error {
        EqStep::Done(soft_err_result(fe))
    } else if let Some(ce) = calc_error {
        EqStep::Done(soft_err_result(ce))
    } else if display_only {
        if result_only {
            EqStep::Done(soft_err_result(
                "a display-only equation has no calculated result to show by itself".to_string(),
            ))
        } else {
            EqStep::Done(ok_math_result(render_tokens_to_math(
                &tokens,
                &local_scope,
                &state.aliases,
            )))
        }
    } else if let Some(var_name) = name {
        let outcome = eval_res.unwrap().unwrap();
        let body_math = render_assignment_body_to_math(
            &var_name,
            &tokens,
            &outcome,
            &local_scope,
            &state.aliases,
            show_result,
            show_substitution,
            show_unit,
            result_only,
            substitute_constants,
            approx,
        );
        if stores_result {
            let is_unl = state.unloaded.contains(&var_name);
            let item = match outcome {
                EvalOutcome::Scalar(mut s) => {
                    s.display_math = Some(body_math.clone());
                    s.display_block = block;
                    s.variable = Some(var_name.clone());
                    s.unloaded = is_unl;
                    ScopeItem::Scalar(s)
                }
                EvalOutcome::Vector(mut v) => {
                    v.display_math = Some(body_math.clone());
                    v.display_block = block;
                    v.variable = Some(var_name.clone());
                    v.unloaded = is_unl;
                    ScopeItem::Vector(v)
                }
                EvalOutcome::Matrix(mut m) => {
                    m.display_math = Some(body_math.clone());
                    m.display_block = block;
                    m.variable = Some(var_name.clone());
                    m.unloaded = is_unl;
                    ScopeItem::Matrix(m)
                }
                EvalOutcome::Alternatives(mut a) => {
                    a.display_math = Some(body_math.clone());
                    a.display_block = block;
                    a.variable = Some(var_name.clone());
                    a.unloaded = is_unl;
                    ScopeItem::Alternatives(a)
                }
            };
            state.set(var_name, item);
        }
        EqStep::Done(ok_math_result(body_math))
    } else {
        let outcome = eval_res.unwrap().unwrap();
        if result_only {
            return EqStep::Done(ok_math_result(render_outcome_to_math(
                &outcome,
                &state.aliases,
                show_unit,
            )));
        }
        let mut body = render_tokens_to_math(&tokens, &local_scope, &state.aliases);
        if show_substitution
            && fn_expanded
            && vector_components(&calc_tokens).is_none()
            && matrix_rows(&calc_tokens).is_none()
        {
            let num_sc = numeric_scope(&local_scope);
            body.push_str("#h(0.25em);#math.eq;#h(0.25em);");
            body.push_str(&render_tokens_to_math(&calc_tokens, &num_sc, &state.aliases));
        }
        let (expanded, has_vars) = if show_substitution {
            expand_variables(tokens, &local_scope, substitute_constants)
        } else {
            (Vec::new(), false)
        };
        let last_visible = if has_vars && show_substitution {
            expanded.as_slice()
        } else {
            tokens
        };
        let is_struct = matches!(outcome, EvalOutcome::Vector(_) | EvalOutcome::Matrix(_));
        let shows_result_step = (is_struct && !structure_equivalent(last_visible, &outcome))
            || matches!(outcome, EvalOutcome::Alternatives(_))
            || match &outcome {
                EvalOutcome::Scalar(s) => !equivalent_tokens(last_visible, &result_tokens(s)),
                _ => false,
            };
        let sign = result_sign_math(
        approx,
        approx == ApproxMode::Auto && outcome_rounded(&outcome),
    );
        if has_vars && show_substitution {
            let sub_sign = if shows_result_step { "#math.eq;" } else { sign };
            body.push_str("#h(0.25em);");
            body.push_str(sub_sign);
            body.push_str("#h(0.25em);");
            body.push_str(&render_tokens_to_math(&expanded, &Vec::new(), &state.aliases));
        }
        if shows_result_step {
            body.push_str("#h(0.25em);");
            body.push_str(sign);
            body.push_str("#h(0.25em);");
            body.push_str(&render_outcome_to_math(&outcome, &state.aliases, show_unit));
        }
        EqStep::Done(ok_math_result(body))
    }
}
