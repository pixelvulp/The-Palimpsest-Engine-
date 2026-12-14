// seed.ada -- the bootstrap interpreter of the archive language,
// grown in Ada (https://github.com/pixelvulp/Ada).
//
// The archive language is self-hosted: its real interpreter lives in
// archive/inter.arc, written in archive itself. This program is only
// the seed -- the smallest layer of compiled code needed to wake that
// interpreter up, the way a palimpsest needs one page of vellum
// beneath every layer of ink.
//
// Usage:
//   seed ENTRY.arc [args...]               direct mode
//   seed --self INTERP.arc ENTRY.arc ...   self-hosted mode

extern fn malloc(n)
extern fn gettimeofday(tv, tz)
extern fn fdopen(fd, mode)
extern fn fgetc(stream)
extern fn isatty(fd)

mut ROOT = nil
mut ENTRY_REST = []
mut PARSE_TOKS = []
mut PARSE_POS = 0
mut STDIN_S = 0
mut ERA_TV = 0

fn err(msg) {
    eprint("! archive: " + msg)
    exit(1)
}

fn bool_v(b) {
    return {"bool": b}
}

fn mget(d, k, dflt) {
    if k in d { return d[k] }
    return dflt
}

fn is_ws_ch(c) {
    return c == " " or c == "\t" or c == "\r" or c == "\n" or c == chr(12) or c == chr(11)
}

fn is_break_ch(c) {
    return is_ws_ch(c) or c == "(" or c == ")" or c == ";" or c == "\""
}

fn escape_char(e) {
    if e == "n" { return "\n" }
    if e == "t" { return "\t" }
    if e == "r" { return "\r" }
    if e == "e" { return chr(27) }
    return e
}

fn is_sym_map(v) {
    if type(v) != "map" { return false }
    return "sym" in v
}

fn is_text_v(v) {
    if type(v) == "str" { return true }
    return is_sym_map(v)
}

fn arc_type(v) {
    let t = type(v)
    if t == "nil" { return "nil" }
    if t == "int" { return "num" }
    if t == "str" { return "str" }
    if t == "list" { return "list" }
    if "bool" in v { return "bool" }
    if "sym" in v { return "dict" }
    if "__closure__" in v or "__builtin__" in v { return "deed" }
    return "dict"
}

fn truthy(v) {
    let t = type(v)
    if t == "nil" { return false }
    if t == "map" {
        if "bool" in v {
            if v["bool"] == 0 { return false }
            return true
        }
    }
    return true
}

fn text_of(v, who) {
    if type(v) == "str" { return v }
    if is_sym_map(v) { return v["sym"] }
    err(who + " expects a string, got " + arc_type(v))
    return ""
}

fn need_num(v, who) {
    if type(v) != "int" {
        err(who + " expects a number, got " + arc_type(v))
    }
    return v
}

fn need_list(v, who) {
    if type(v) != "list" {
        err(who + " expects a list, got " + arc_type(v))
    }
    return v
}

fn need_dict(v, who) {
    if type(v) != "map" {
        err(who + " expects a table, got " + arc_type(v))
    }
    return v
}

fn check_args(avs, n, who) {
    if len(avs) != n {
        err(who + " expects " + str(n) + " arg(s), got " + str(len(avs)))
    }
}

fn arc_eq(a, b) {
    let ta = arc_type(a)
    let tb = arc_type(b)
    if ta == "deed" or tb == "deed" { return false }
    if ta == "nil" and tb == "nil" { return true }
    if ta == "num" and tb == "num" { return a == b }
    if is_text_v(a) and is_text_v(b) {
        return text_of(a, "=") == text_of(b, "=")
    }
    if ta == "list" and tb == "list" {
        if len(a) != len(b) { return false }
        mut i = 0
        while i < len(a) {
            if not arc_eq(a[i], b[i]) { return false }
            set i += 1
        }
        return true
    }
    if ta == "dict" and tb == "dict" {
        if len(a) != len(b) { return false }
        for k, val in a {
            if not (k in b) { return false }
            if not arc_eq(val, b[k]) { return false }
        }
        return true
    }
    return false
}

fn arc_repr(v) {
    let t = arc_type(v)
    if t == "nil" { return "nil" }
    if t == "bool" {
        if v["bool"] == 0 { return "false" }
        return "true"
    }
    if t == "num" { return str(v) }
    if t == "str" { return v }
    if t == "list" {
        mut out = "("
        mut i = 0
        while i < len(v) {
            if i > 0 { set out = out + " " }
            set out = out + arc_repr(v[i])
            set i += 1
        }
        return out + ")"
    }
    if is_sym_map(v) { return v["sym"] }
    if "__closure__" in v or "__deed__" in v {
        let nm = mget(v, "name", nil)
        if type(nm) == "str" {
            if nm != "" { return "<deed " + nm + ">" }
        }
        return "<deed anonymous>"
    }
    if "__builtin__" in v { return "<builtin " + v["__builtin__"] + ">" }
    mut out = "{"
    mut first = true
    for k, val in v {
        if not first { set out = out + " " }
        set out = out + k + ": " + arc_repr(val)
        set first = false
    }
    return out + "}"
}

fn join_repr(avs) {
    mut out = ""
    mut i = 0
    while i < len(avs) {
        if i > 0 { set out = out + " " }
        set out = out + arc_repr(avs[i])
        set i += 1
    }
    return out
}

fn compare_values(a, b, who) {
    let ta = arc_type(a)
    let tb = arc_type(b)
    if ta == "num" and tb == "num" {
        if a < b { return -1 }
        if a > b { return 1 }
        return 0
    }
    if is_text_v(a) and is_text_v(b) {
        let x = text_of(a, who)
        let y = text_of(b, who)
        if x < y { return -1 }
        if x > y { return 1 }
        return 0
    }
    err(who + " cannot compare " + ta + " and " + tb)
    return 0
}

fn find_from(s, sub, from) {
    let n = len(s)
    let m = len(sub)
    if m == 0 { return from }
    if n < m { return -1 }
    if from + m > n { return -1 }
    mut i = from
    while i <= n - m {
        if slice(s, i, i + m) == sub { return i }
        set i += 1
    }
    return -1
}

fn text_slice(s, a, b) {
    let n = len(s)
    mut lo = a
    mut hi = b
    if lo < 0 { set lo = lo + n }
    if hi < 0 { set hi = hi + n }
    if lo < 0 { set lo = 0 }
    if lo > n { set lo = n }
    if hi < 0 { set hi = 0 }
    if hi > n { set hi = n }
    return slice(s, lo, hi)
}

fn list_slice(l, a, b) {
    let n = len(l)
    mut lo = a
    mut hi = b
    if lo < 0 { set lo = lo + n }
    if hi < 0 { set hi = hi + n }
    if lo < 0 { set lo = 0 }
    if lo > n { set lo = n }
    if hi < 0 { set hi = 0 }
    if hi > n { set hi = n }
    let out = []
    while lo < hi {
        push(out, l[lo])
        set lo += 1
    }
    return out
}

fn parse_num(s) {
    let n = len(s)
    mut i = 0
    if n > 0 {
        if s[0] == "+" or s[0] == "-" { set i = 1 }
    }
    if i >= n { return nil }
    mut j = i
    while j < n {
        if s[j] < "0" or s[j] > "9" { break }
        set j += 1
    }
    if j == i { return nil }
    if j == n { return int(s) }
    if s[j] != "." { return nil }
    set j += 1
    mut k = j
    while k < n {
        if s[k] < "0" or s[k] > "9" { break }
        set k += 1
    }
    if k != n { return nil }
    return int(slice(s, 0, j - 1))
}

fn tokenize(src) {
    let toks = []
    let n = len(src)
    mut i = 0
    while i < n {
        let c = src[i]
        if is_ws_ch(c) {
            set i += 1
        } elif c == ";" {
            while i < n {
                if src[i] == "\n" { break }
                set i += 1
            }
        } elif c == "(" or c == ")" {
            push(toks, ["punct", c])
            set i += 1
        } elif c == "\"" {
            set i += 1
            mut buf = ""
            while true {
                if i >= n { err("unterminated string literal") }
                let ch = src[i]
                if ch == "\"" { break }
                if ch == "\\" and i + 1 < n {
                    set buf = buf + escape_char(src[i + 1])
                    set i += 2
                } else {
                    set buf = buf + ch
                    set i += 1
                }
            }
            set i += 1
            push(toks, ["str", buf])
        } else {
            let j = i
            while i < n {
                if is_break_ch(src[i]) { break }
                set i += 1
            }
            push(toks, ["atom", slice(src, j, i)])
        }
    }
    return toks
}

fn classify_atom(s) {
    if s == "true" { return bool_v(true) }
    if s == "false" { return bool_v(false) }
    if s == "nil" { return nil }
    let num = parse_num(s)
    if num != nil { return num }
    return {"sym": s}
}

fn read_form() {
    set PARSE_POS += 1
    if PARSE_POS > len(PARSE_TOKS) { err("unexpected end of input") }
    let tok = PARSE_TOKS[PARSE_POS - 1]
    if tok[0] == "punct" {
        if tok[1] == "(" {
            let out = []
            while true {
                if PARSE_POS >= len(PARSE_TOKS) { err("unbalanced ( ... )") }
                let nxt = PARSE_TOKS[PARSE_POS]
                if nxt[0] == "punct" {
                    if nxt[1] == ")" {
                        set PARSE_POS += 1
                        break
                    }
                }
                push(out, read_form())
            }
            return out
        }
        err("unexpected )")
    }
    if tok[0] == "str" { return tok[1] }
    return classify_atom(tok[1])
}

fn parse_all(src) {
    set PARSE_TOKS = tokenize(src)
    set PARSE_POS = 0
    let out = []
    while PARSE_POS < len(PARSE_TOKS) {
        push(out, read_form())
    }
    return out
}

fn child_env(parent) {
    return {"__parent__": parent}
}

fn env_get(env, name) {
    mut cur = env
    while true {
        if name in cur { return cur[name] }
        let par = cur["__parent__"]
        if type(par) == "nil" { break }
        set cur = par
    }
    err("unbound symbol: " + name)
    return nil
}

fn mk_closure(name, params, body, env) {
    if type(params) != "list" { err("deed parameters must be names") }
    let names = []
    for p in params {
        if not is_sym_map(p) { err("deed parameters must be names") }
        push(names, p["sym"])
    }
    if type(body) != "list" { err("deed body must be forms") }
    return {"__closure__": 1, "name": name, "params": names, "body": body, "env": env}
}

fn apply_fn(f, avs) {
    if type(f) != "map" { err("not a deed: " + arc_repr(f)) }
    if "__closure__" in f or "__deed__" in f {
        let fenv = mget(f, "env", nil)
        let fparams = mget(f, "params", nil)
        let fbody = mget(f, "body", nil)
        let fname = mget(f, "name", nil)
        if type(fparams) != "list" or type(fbody) != "list" {
            err("malformed deed: " + arc_repr(f))
        }
        if len(fparams) != len(avs) {
            mut nm = "anonymous"
            if type(fname) == "str" {
                if fname != "" { set nm = fname }
            }
            err("deed " + nm + " expects " + str(len(fparams)) + " arg(s), got " + str(len(avs)))
        }
        let e = child_env(fenv)
        mut i = 0
        while i < len(fparams) {
            e[fparams[i]] = avs[i]
            set i += 1
        }
        if type(fname) == "str" {
            if fname != "" { e[fname] = f }
        }
        mut r = nil
        for form in fbody {
            set r = evaluate(form, e)
        }
        return r
    }
    if "__builtin__" in f {
        return call_builtin(f["__builtin__"], avs)
    }
    err("not a deed: " + arc_repr(f))
    return nil
}

fn eval_call(x, env) {
    let f = evaluate(x[0], env)
    let avs = []
    mut i = 1
    while i < len(x) {
        push(avs, evaluate(x[i], env))
        set i += 1
    }
    return apply_fn(f, avs)
}

fn eval_form(x, env, op) {
    let n = len(x)
    if op == "quote" {
        if n != 2 { err("quote expects one form") }
        return x[1]
    }
    if op == "if" {
        if n < 3 { err("if expects (if test then [else])") }
        if truthy(evaluate(x[1], env)) { return evaluate(x[2], env) }
        if n > 3 { return evaluate(x[3], env) }
        return nil
    }
    if op == "do" {
        mut r = nil
        mut i = 1
        while i < n {
            set r = evaluate(x[i], env)
            set i += 1
        }
        return r
    }
    if op == "stratum" {
        if n != 3 or not is_sym_map(x[1]) {
            err("stratum expects (stratum name value)")
        }
        env[x[1]["sym"]] = evaluate(x[2], env)
        return nil
    }
    if op == "fn" {
        return mk_closure(nil, x[1], list_slice(x, 2, n), env)
    }
    if op == "deed" {
        if n < 3 { err("deed expects (deed name (params) body...)") }
        mut dname = nil
        mut params = nil
        mut body = nil
        if is_sym_map(x[1]) {
            if type(x[2]) != "list" { err("deed parameters must be names") }
            set dname = x[1]["sym"]
            set params = x[2]
            set body = list_slice(x, 3, n)
        } elif type(x[1]) == "list" {
            if len(x[1]) < 1 { err("deed expects a name") }
            if not is_sym_map(x[1][0]) { err("deed expects a name") }
            set dname = x[1][0]["sym"]
            set params = list_slice(x[1], 1, len(x[1]))
            set body = list_slice(x, 2, n)
        } else {
            err("deed expects (deed name (params) body...)")
        }
        let clo = mk_closure(dname, params, body, env)
        env[dname] = clo
        return nil
    }
    if op == "let" {
        let child = child_env(env)
        let binds = x[1]
        if type(binds) != "list" { err("let bindings must be a list") }
        for b in binds {
            if type(b) != "list" or len(b) != 2 or not is_sym_map(b[0]) {
                err("let binding expects (name value)")
            }
            child[b[0]["sym"]] = evaluate(b[1], child)
        }
        mut r = nil
        mut i = 2
        while i < n {
            set r = evaluate(x[i], child)
            set i += 1
        }
        return r
    }
    if op == "while" {
        while truthy(evaluate(x[1], env)) {
            mut i = 2
            while i < n {
                evaluate(x[i], env)
                set i += 1
            }
        }
        return nil
    }
    if op == "and" {
        mut r = bool_v(true)
        mut i = 1
        while i < n {
            set r = evaluate(x[i], env)
            if not truthy(r) { return bool_v(false) }
            set i += 1
        }
        return r
    }
    if op == "or" {
        mut i = 1
        while i < n {
            let r = evaluate(x[i], env)
            if truthy(r) { return r }
            set i += 1
        }
        return bool_v(false)
    }
    return eval_call(x, env)
}

fn evaluate(x, env) {
    let t = type(x)
    if t == "map" {
        if "sym" in x { return env_get(env, x["sym"]) }
        return x
    }
    if t == "list" {
        if len(x) == 0 { err("cannot evaluate the empty form ()") }
        let head = x[0]
        if is_sym_map(head) {
            return eval_form(x, env, head["sym"])
        }
        return eval_call(x, env)
    }
    return x
}

fn bi_plus(avs) {
    mut acc = 0
    for x in avs {
        set acc = acc + need_num(x, "+")
    }
    return acc
}

fn bi_minus(avs) {
    if len(avs) == 0 { err("- expects at least 1 arg(s), got 0") }
    mut acc = need_num(avs[0], "-")
    if len(avs) == 1 { return 0 - acc }
    mut i = 1
    while i < len(avs) {
        set acc = acc - need_num(avs[i], "-")
        set i += 1
    }
    return acc
}

fn bi_times(avs) {
    mut acc = 1
    for x in avs {
        set acc = acc * need_num(x, "*")
    }
    return acc
}

fn bi_div(avs) {
    check_args(avs, 2, "/")
    let a = need_num(avs[0], "/")
    let b = need_num(avs[1], "/")
    if b == 0 { err("division by zero") }
    return a / b
}

fn bi_mod(avs) {
    check_args(avs, 2, "%")
    let a = need_num(avs[0], "%")
    let b = need_num(avs[1], "%")
    if b == 0 { err("modulo by zero") }
    mut r = a % b
    if r != 0 {
        if (a < 0) != (b < 0) { set r = r + b }
    }
    return r
}

fn bi_eq(avs) {
    check_args(avs, 2, "=")
    return bool_v(arc_eq(avs[0], avs[1]))
}

fn bi_ne(avs) {
    check_args(avs, 2, "!=")
    return bool_v(not arc_eq(avs[0], avs[1]))
}

fn bi_lt(avs) {
    check_args(avs, 2, "<")
    return bool_v(compare_values(avs[0], avs[1], "<") == -1)
}

fn bi_gt(avs) {
    check_args(avs, 2, ">")
    return bool_v(compare_values(avs[0], avs[1], ">") == 1)
}

fn bi_le(avs) {
    check_args(avs, 2, "<=")
    return bool_v(compare_values(avs[0], avs[1], "<=") != 1)
}

fn bi_ge(avs) {
    check_args(avs, 2, ">=")
    return bool_v(compare_values(avs[0], avs[1], ">=") != -1)
}

fn bi_not(avs) {
    check_args(avs, 1, "not")
    return bool_v(not truthy(avs[0]))
}

fn bi_list(avs) {
    let out = []
    for x in avs {
        push(out, x)
    }
    return out
}

fn bi_cons(avs) {
    check_args(avs, 2, "cons")
    let l = need_list(avs[1], "cons")
    let out = [avs[0]]
    for x in l {
        push(out, x)
    }
    return out
}

fn bi_head(avs) {
    check_args(avs, 1, "head")
    let l = need_list(avs[0], "head")
    if len(l) == 0 { err("head: empty list") }
    return l[0]
}

fn bi_tail(avs) {
    check_args(avs, 1, "tail")
    let l = need_list(avs[0], "tail")
    let out = []
    mut i = 1
    while i < len(l) {
        push(out, l[i])
        set i += 1
    }
    return out
}

fn bi_len(avs) {
    check_args(avs, 1, "len")
    let v = avs[0]
    let t = arc_type(v)
    if t == "list" { return len(v) }
    if t == "str" { return len(v) }
    if is_sym_map(v) { return len(v["sym"]) }
    if t == "dict" { return len(v) }
    err("len expects a list or string, got " + t)
    return 0
}

fn bi_nth(avs) {
    check_args(avs, 2, "nth")
    let l = avs[0]
    if type(l) != "list" { err("nth expects a list, got " + arc_type(l)) }
    let idx = need_num(avs[1], "nth")
    if idx < 0 or idx >= len(l) {
        err("nth: index " + str(idx) + " outside a list of " + str(len(l)))
    }
    return l[idx]
}

fn bi_push(avs) {
    check_args(avs, 2, "push")
    let l = need_list(avs[0], "push")
    push(l, avs[1])
    return l
}

fn bi_set_nth(avs) {
    check_args(avs, 3, "set-nth")
    let l = need_list(avs[0], "set-nth")
    let idx = need_num(avs[1], "set-nth")
    if idx < 0 or idx >= len(l) {
        err("set-nth: index " + str(idx) + " outside a list of " + str(len(l)))
    }
    l[idx] = avs[2]
    return l
}

fn bi_slice(avs) {
    check_args(avs, 3, "slice")
    let v = avs[0]
    let a = need_num(avs[1], "slice")
    let b = need_num(avs[2], "slice")
    if type(v) == "list" { return list_slice(v, a, b) }
    if is_text_v(v) { return text_slice(text_of(v, "slice"), a, b) }
    err("slice expects a list or string, got " + arc_type(v))
    return nil
}

fn bi_cat(avs) {
    mut out = ""
    for x in avs {
        set out = out + text_of(x, "cat")
    }
    return out
}

fn bi_str_len(avs) {
    check_args(avs, 1, "str-len")
    return len(text_of(avs[0], "str-len"))
}

fn bi_sub(avs) {
    check_args(avs, 3, "sub")
    return text_slice(text_of(avs[0], "sub"), need_num(avs[1], "sub"), need_num(avs[2], "sub"))
}

fn bi_split(avs) {
    check_args(avs, 2, "split")
    let s = text_of(avs[0], "split")
    let sep = text_of(avs[1], "split")
    if len(sep) == 0 { err("split: separator may not be empty") }
    let out = []
    mut pos = 0
    while true {
        let f = find_from(s, sep, pos)
        if f < 0 { break }
        push(out, text_slice(s, pos, f))
        set pos = f + len(sep)
    }
    push(out, text_slice(s, pos, len(s)))
    return out
}

fn bi_find(avs) {
    check_args(avs, 2, "find")
    let s = text_of(avs[0], "find")
    let sub = text_of(avs[1], "find")
    if len(sub) == 0 { return 0 }
    mut i = 0
    while i <= len(s) - len(sub) {
        if slice(s, i, i + len(sub)) == sub { return i }
        set i += 1
    }
    return -1
}

fn bi_upper(avs) {
    check_args(avs, 1, "upper")
    let s = text_of(avs[0], "upper")
    mut out = ""
    mut i = 0
    while i < len(s) {
        let c = s[i]
        if c >= "a" and c <= "z" {
            set out = out + chr(ord(c) - 32)
        } else {
            set out = out + c
        }
        set i += 1
    }
    return out
}

fn bi_lower(avs) {
    check_args(avs, 1, "lower")
    let s = text_of(avs[0], "lower")
    mut out = ""
    mut i = 0
    while i < len(s) {
        let c = s[i]
        if c >= "A" and c <= "Z" {
            set out = out + chr(ord(c) + 32)
        } else {
            set out = out + c
        }
        set i += 1
    }
    return out
}

fn bi_trim(avs) {
    check_args(avs, 1, "trim")
    let s = text_of(avs[0], "trim")
    let n = len(s)
    let b = n - 1
    mut a = 0
    while a <= b {
        if not is_ws_ch(s[a]) { break }
        set a += 1
    }
    mut e = b
    while e >= a {
        if not is_ws_ch(s[e]) { break }
        set e -= 1
    }
    return slice(s, a, e + 1)
}

fn bi_num_str(avs) {
    check_args(avs, 1, "num->str")
    let v = avs[0]
    if type(v) != "int" {
        err("num->str expects a number, got " + arc_type(v))
    }
    return str(v)
}

fn bi_str_num(avs) {
    check_args(avs, 1, "str->num")
    return parse_num(bi_trim([text_of(avs[0], "str->num")]))
}

fn bi_dict(avs) {
    let d = {}
    mut i = 0
    while i + 1 < len(avs) {
        d[text_of(avs[i], "dict")] = avs[i + 1]
        set i += 2
    }
    return d
}

fn bi_get(avs) {
    if len(avs) < 2 { err("get expects 2 or 3 arg(s), got " + str(len(avs))) }
    let d = need_dict(avs[0], "get")
    let k = text_of(avs[1], "get")
    if k in d { return d[k] }
    if len(avs) >= 3 { return avs[2] }
    return nil
}

fn bi_put(avs) {
    check_args(avs, 3, "put")
    let d = need_dict(avs[0], "put")
    d[text_of(avs[1], "put")] = avs[2]
    return d
}

fn bi_has(avs) {
    check_args(avs, 2, "has")
    let d = need_dict(avs[0], "has")
    return bool_v(text_of(avs[1], "has") in d)
}

fn bi_keys(avs) {
    check_args(avs, 1, "keys")
    let d = need_dict(avs[0], "keys")
    let out = []
    for k, v in d {
        push(out, k)
    }
    return out
}

fn bi_print(avs) {
    write(join_repr(avs) + "\n")
    return nil
}

fn bi_whisper(avs) {
    let s = join_repr(avs)
    write(s)
    return s
}

fn bi_read_line(avs) {
    mut line = ""
    while true {
        let c = fgetc(STDIN_S)
        if c < 0 or c > 255 {
            if line == "" { return nil }
            return line
        }
        if c == 10 { return line }
        set line = line + chr(c)
    }
}

fn slurp_text(p) {
    if not is_file(p) { err("slurp: cannot read " + p) }
    return read(p)
}

fn bi_slurp(avs) {
    check_args(avs, 1, "slurp")
    return slurp_text(text_of(avs[0], "slurp"))
}

fn bi_spit(avs) {
    check_args(avs, 2, "spit")
    let p = text_of(avs[0], "spit")
    let s = text_of(avs[1], "spit")
    if is_dir(p) { err("spit: cannot write " + p) }
    write_file(p, s)
    return nil
}

fn bi_era(avs) {
    gettimeofday(ERA_TV, 0)
    return peek64(ERA_TV) * 1000 + peek64(ERA_TV + 8) / 1000
}

fn bi_argv(avs) {
    let out = [program]
    for a in args {
        push(out, a)
    }
    return out
}

fn bi_entry_args(avs) {
    let out = []
    for x in ENTRY_REST {
        push(out, x)
    }
    return out
}

fn bi_root_env(avs) {
    return ROOT
}

fn bi_apply_fn(avs) {
    check_args(avs, 2, "apply-fn")
    let l = need_list(avs[1], "apply-fn")
    return apply_fn(avs[0], l)
}

fn bi_type(avs) {
    check_args(avs, 1, "type")
    return arc_type(avs[0])
}

fn bi_is_tty(avs) {
    return bool_v(isatty(1) == 1)
}

fn bi_error(avs) {
    check_args(avs, 1, "error")
    err(text_of(avs[0], "error"))
    return nil
}

fn call_builtin(name, avs) {
    if name == "+" { return bi_plus(avs) }
    if name == "-" { return bi_minus(avs) }
    if name == "*" { return bi_times(avs) }
    if name == "/" { return bi_div(avs) }
    if name == "%" { return bi_mod(avs) }
    if name == "=" { return bi_eq(avs) }
    if name == "!=" { return bi_ne(avs) }
    if name == "<" { return bi_lt(avs) }
    if name == ">" { return bi_gt(avs) }
    if name == "<=" { return bi_le(avs) }
    if name == ">=" { return bi_ge(avs) }
    if name == "not" { return bi_not(avs) }
    if name == "list" { return bi_list(avs) }
    if name == "cons" { return bi_cons(avs) }
    if name == "head" { return bi_head(avs) }
    if name == "tail" { return bi_tail(avs) }
    if name == "len" { return bi_len(avs) }
    if name == "nth" { return bi_nth(avs) }
    if name == "push" { return bi_push(avs) }
    if name == "set-nth" { return bi_set_nth(avs) }
    if name == "slice" { return bi_slice(avs) }
    if name == "cat" { return bi_cat(avs) }
    if name == "str-len" { return bi_str_len(avs) }
    if name == "sub" { return bi_sub(avs) }
    if name == "split" { return bi_split(avs) }
    if name == "find" { return bi_find(avs) }
    if name == "upper" { return bi_upper(avs) }
    if name == "lower" { return bi_lower(avs) }
    if name == "trim" { return bi_trim(avs) }
    if name == "num->str" { return bi_num_str(avs) }
    if name == "str->num" { return bi_str_num(avs) }
    if name == "dict" { return bi_dict(avs) }
    if name == "get" { return bi_get(avs) }
    if name == "put" { return bi_put(avs) }
    if name == "has" { return bi_has(avs) }
    if name == "keys" { return bi_keys(avs) }
    if name == "print" { return bi_print(avs) }
    if name == "whisper" { return bi_whisper(avs) }
    if name == "read-line" { return bi_read_line(avs) }
    if name == "slurp" { return bi_slurp(avs) }
    if name == "spit" { return bi_spit(avs) }
    if name == "era" { return bi_era(avs) }
    if name == "argv" { return bi_argv(avs) }
    if name == "entry-args" { return bi_entry_args(avs) }
    if name == "root-env" { return bi_root_env(avs) }
    if name == "apply-fn" { return bi_apply_fn(avs) }
    if name == "type" { return bi_type(avs) }
    if name == "is-tty" { return bi_is_tty(avs) }
    if name == "error" { return bi_error(avs) }
    err("unbound builtin: " + name)
    return nil
}

fn build_root() {
    set ROOT = {"__parent__": nil}
    let names = ["+", "-", "*", "/", "%", "=", "!=", "<", ">", "<=", ">=",
                 "not", "list", "cons", "head", "tail", "len", "nth", "push",
                 "set-nth", "slice", "cat", "str-len", "sub", "split", "find",
                 "upper", "lower", "trim", "num->str", "str->num", "dict",
                 "get", "put", "has", "keys", "print", "whisper", "read-line",
                 "slurp", "spit", "era", "argv", "entry-args", "root-env",
                 "apply-fn", "type", "is-tty", "error"]
    for nm in names {
        ROOT[nm] = {"__builtin__": nm}
    }
}

fn load_file(path, env) {
    let forms = parse_all(slurp_text(path))
    for f in forms {
        evaluate(f, env)
    }
}

fn dir_of(p) {
    let n = len(p)
    mut i = n - 1
    while i >= 0 {
        if p[i] == "/" {
            if i == 0 { return "/" }
            return slice(p, 0, i)
        }
        set i -= 1
    }
    return "."
}

fn main() {
    set STDIN_S = fdopen(0, "r")
    set ERA_TV = malloc(16)
    let nargs = len(args)
    mut self_mode = false
    if nargs >= 1 {
        if args[0] == "--self" { set self_mode = true }
    }
    if self_mode {
        if nargs < 3 { err("usage: seed --self INTERP.arc ENTRY.arc [args...]") }
        mut i = 3
        while i < nargs {
            push(ENTRY_REST, args[i])
            set i += 1
        }
    } else {
        if nargs < 1 { err("usage: seed ENTRY.arc [args...] (or --self INTERP ENTRY)") }
        mut i = 1
        while i < nargs {
            push(ENTRY_REST, args[i])
            set i += 1
        }
    }
    build_root()
    if self_mode {
        load_file(args[1], ROOT)
    } else {
        let c1 = dir_of(program) + "/../archive/core.arc"
        if exists(c1) {
            load_file(c1, ROOT)
        } else {
            if exists("archive/core.arc") { load_file("archive/core.arc", ROOT) }
        }
        load_file(args[0], ROOT)
    }
}
