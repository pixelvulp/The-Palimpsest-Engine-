#!/usr/bin/env python3
"""archive seed — the bootstrap interpreter.

The archive language is self-hosted: its real interpreter lives in
archive/inter.arc, written in archive itself. This file is only the
seed husk — the smallest layer of Python needed to wake that
interpreter up, the way a palimpsest needs one page of vellum beneath
every layer of ink.

Usage:
    python3 tools/seed.py ENTRY.arc [args...]            direct mode
    python3 tools/seed.py --self INTERP.arc ENTRY.arc [args...]
                                                         self-hosted mode
"""

import os
import sys
import time
import threading

ROOT_DIR = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))


class Symbol(str):
    __slots__ = ()


class ArcError(Exception):
    pass


def truthy(v):
    return v is not None and v is not False


def arc_type(v):
    if v is None:
        return "nil"
    if isinstance(v, bool):
        return "bool"
    if isinstance(v, (int, float)):
        return "num"
    if isinstance(v, str):
        return "str"
    if isinstance(v, list):
        return "list"
    if isinstance(v, dict):
        if "__closure__" in v:
            return "deed"
        return "dict"
    if callable(v):
        return "deed"
    return "unknown"


def arc_repr(v):
    t = arc_type(v)
    if t == "nil":
        return "nil"
    if t == "bool":
        return "true" if v else "false"
    if t == "num":
        if isinstance(v, float) and v == int(v) and abs(v) < 1e15:
            return str(int(v))
        return str(v)
    if t == "str":
        return v
    if t == "list":
        return "(" + " ".join(arc_repr(x) for x in v) + ")"
    if t == "deed":
        if isinstance(v, dict):
            return "<deed %s>" % (v.get("name") or "anonymous")
        return "<builtin %s>" % getattr(v, "arc_name", "?")
    if t == "dict":
        return "{" + " ".join("%s: %s" % (k, arc_repr(x)) for k, x in v.items()) + "}"
    return str(v)


ESCAPES = {"n": "\n", "t": "\t", "r": "\r", "e": "\x1b", '"': '"', "\\": "\\"}


def tokenize(src):
    toks = []
    i, n = 0, len(src)
    while i < n:
        c = src[i]
        if c in " \t\r\n":
            i += 1
            continue
        if c == ";":
            while i < n and src[i] != "\n":
                i += 1
            continue
        if c in "()":
            toks.append(c)
            i += 1
            continue
        if c == '"':
            i += 1
            buf = []
            while i < n and src[i] != '"':
                if src[i] == "\\" and i + 1 < n:
                    buf.append(ESCAPES.get(src[i + 1], src[i + 1]))
                    i += 2
                else:
                    buf.append(src[i])
                    i += 1
            if i >= n:
                raise ArcError("unterminated string literal")
            i += 1
            toks.append(("str", "".join(buf)))
            continue
        j = i
        while i < n and src[i] not in ' \t\r\n();"':
            i += 1
        toks.append(("atom", src[j:i]))
    return toks


def parse_all(src):
    toks = tokenize(src)
    out = []

    def read():
        if pos[0] >= len(toks):
            raise ArcError("unexpected end of input")
        t = toks[pos[0]]
        pos[0] += 1
        if t == "(":
            lst = []
            while True:
                if pos[0] >= len(toks):
                    raise ArcError("unbalanced ( ... )")
                if toks[pos[0]] == ")":
                    pos[0] += 1
                    break
                lst.append(read())
            return lst
        if t == ")":
            raise ArcError("unexpected )")
        kind, val = t
        if kind == "str":
            return val
        if val == "true":
            return True
        if val == "false":
            return False
        if val == "nil":
            return None
        try:
            return int(val)
        except ValueError:
            pass
        try:
            return float(val)
        except ValueError:
            pass
        return Symbol(val)

    pos = [0]
    while pos[0] < len(toks):
        out.append(read())
    return out


def env_new(parent=None):
    return {"__parent__": parent}


def env_get(env, name):
    e = env
    while e is not None:
        if name in e:
            return e[name]
        e = e["__parent__"]
    raise ArcError("unbound symbol: %s" % name)


def make_closure(name, params, body, env):
    ps = []
    for p in params:
        if not isinstance(p, Symbol):
            raise ArcError("deed parameters must be names")
        ps.append(str(p))
    return {"__closure__": True, "name": name, "params": ps, "body": body, "env": env}


def apply_fn(f, args):
    if isinstance(f, dict) and f.get("__closure__"):
        e = env_new(f["env"])
        ps = f["params"]
        if len(args) != len(ps):
            raise ArcError(
                "deed %s expects %d arg(s), got %d"
                % (f["name"] or "anonymous", len(ps), len(args))
            )
        for p, a in zip(ps, args):
            e[p] = a
        if f["name"]:
            e[f["name"]] = f
        r = None
        for b in f["body"]:
            r = evaluate(b, e)
        return r
    if callable(f):
        return f(*args)
    raise ArcError("not a deed: %s" % arc_repr(f))


def evaluate(x, env):
    if isinstance(x, Symbol):
        return env_get(env, x)
    if not isinstance(x, list):
        return x
    if not x:
        raise ArcError("cannot evaluate the empty form ()")
    op = x[0]
    if isinstance(op, Symbol):
        if op == "quote":
            if len(x) != 2:
                raise ArcError("quote expects one form")
            return x[1]
        if op == "if":
            if truthy(evaluate(x[1], env)):
                return evaluate(x[2], env)
            if len(x) > 3:
                return evaluate(x[3], env)
            return None
        if op == "do":
            r = None
            for f in x[1:]:
                r = evaluate(f, env)
            return r
        if op == "stratum":
            if len(x) != 3 or not isinstance(x[1], Symbol):
                raise ArcError("stratum expects (stratum name value)")
            env[x[1]] = evaluate(x[2], env)
            return None
        if op == "fn":
            return make_closure(None, x[1], x[2:], env)
        if op == "deed":
            if isinstance(x[1], Symbol):
                name, params, body = str(x[1]), x[2], x[3:]
            else:
                name, params, body = str(x[1][0]), x[1][1:], x[2:]
            clo = make_closure(name, params, body, env)
            env[name] = clo
            return None
        if op == "let":
            child = env_new(env)
            for b in x[1]:
                if len(b) != 2:
                    raise ArcError("let binding expects (name value)")
                child[b[0]] = evaluate(b[1], child)
            r = None
            for f in x[2:]:
                r = evaluate(f, child)
            return r
        if op == "while":
            r = None
            while truthy(evaluate(x[1], env)):
                for f in x[2:]:
                    r = evaluate(f, env)
            return r
        if op == "and":
            r = True
            for f in x[1:]:
                r = evaluate(f, env)
                if not truthy(r):
                    return False
            return r
        if op == "or":
            for f in x[1:]:
                r = evaluate(f, env)
                if truthy(r):
                    return r
            return False
    f = evaluate(op, env)
    args = [evaluate(a, env) for a in x[1:]]
    return apply_fn(f, args)


def need_str(v, who):
    if not isinstance(v, str):
        raise ArcError("%s expects a string, got %s" % (who, arc_type(v)))
    return v


def need_num(v, who):
    if arc_type(v) != "num":
        raise ArcError("%s expects a number, got %s" % (who, arc_type(v)))
    return v


def need_list(v, who):
    if not isinstance(v, list):
        raise ArcError("%s expects a list, got %s" % (who, arc_type(v)))
    return v


def need_dict(v, who):
    if not isinstance(v, dict):
        raise ArcError("%s expects a table, got %s" % (who, arc_type(v)))
    return v


def bi_plus(*xs):
    r = 0
    for x in xs:
        r += need_num(x, "+")
    return r


def bi_minus(a, *rest):
    need_num(a, "-")
    if not rest:
        return -a
    r = a
    for x in rest:
        r -= need_num(x, "-")
    return r


def bi_times(*xs):
    r = 1
    for x in xs:
        r *= need_num(x, "*")
    return r


def bi_div(a, b):
    need_num(a, "/")
    need_num(b, "/")
    if b == 0:
        raise ArcError("division by zero")
    return a / b


def bi_mod(a, b):
    need_num(a, "%")
    need_num(b, "%")
    if b == 0:
        raise ArcError("modulo by zero")
    return a % b


def bi_cat(*xs):
    return "".join(need_str(x, "cat") for x in xs)


def bi_get(d, k, *default):
    need_dict(d, "get")
    if k in d:
        return d[k]
    if default:
        return default[0]
    return None


def bi_put(d, k, v):
    need_dict(d, "put")
    d[k] = v
    return d


def bi_nth(l, i):
    if not isinstance(l, list):
        raise ArcError("nth expects a list, got %s: %s" % (arc_type(l), arc_repr(l)[:120]))
    if i < 0 or i >= len(l):
        raise ArcError("nth: index %d outside a list of %d" % (i, len(l)))
    return l[i]

def _old_bi_nth(l, i):
    need_list(l, "nth")
    if i < 0 or i >= len(l):
        raise ArcError("nth: index %d outside a list of %d" % (i, len(l)))
    return l[i]


def bi_push(l, x):
    need_list(l, "push")
    l.append(x)
    return l


def bi_set_nth(l, i, v):
    need_list(l, "set-nth")
    if i < 0 or i >= len(l):
        raise ArcError("set-nth: index %d outside a list of %d" % (i, len(l)))
    l[i] = v
    return l


def bi_slice(v, a, b):
    return v[a:b]


def bi_split(s, sep):
    need_str(s, "split")
    need_str(sep, "split")
    if sep == "":
        raise ArcError("split: separator may not be empty")
    return s.split(sep)


def bi_str_num(s):
    need_str(s, "str->num")
    try:
        return int(s)
    except ValueError:
        pass
    try:
        return float(s)
    except ValueError:
        return None


def bi_read_line():
    line = sys.stdin.readline()
    if line == "":
        return None
    return line.rstrip("\n")


def build_root(rest_args):
    root = env_new()

    def reg(name, fn):
        fn.arc_name = name
        root[name] = fn

    reg("+", bi_plus)
    reg("-", bi_minus)
    reg("*", bi_times)
    reg("/", bi_div)
    reg("%", bi_mod)
    reg("=", lambda a, b: a == b)
    reg("!=", lambda a, b: a != b)
    reg("<", lambda a, b: a < b)
    reg(">", lambda a, b: a > b)
    reg("<=", lambda a, b: a <= b)
    reg(">=", lambda a, b: a >= b)
    reg("not", lambda v: not truthy(v))
    reg("list", lambda *xs: list(xs))
    reg("cons", lambda x, l: [x] + need_list(l, "cons"))
    reg("head", lambda l: need_list(l, "head")[0])
    reg("tail", lambda l: need_list(l, "tail")[1:])
    reg("len", lambda v: len(v))
    reg("nth", bi_nth)
    reg("push", bi_push)
    reg("set-nth", bi_set_nth)
    reg("slice", bi_slice)
    reg("cat", bi_cat)
    reg("str-len", lambda s: len(need_str(s, "str-len")))
    reg("sub", lambda s, a, b: need_str(s, "sub")[a:b])
    reg("split", bi_split)
    reg("find", lambda s, sub: need_str(s, "find").find(need_str(sub, "find")))
    reg("upper", lambda s: need_str(s, "upper").upper())
    reg("lower", lambda s: need_str(s, "lower").lower())
    reg("trim", lambda s: need_str(s, "trim").strip())
    reg("num->str", lambda v: arc_repr(need_num(v, "num->str")))
    reg("str->num", bi_str_num)
    reg("dict", lambda *kvs: dict(zip(kvs[0::2], kvs[1::2])))
    reg("get", bi_get)
    reg("put", bi_put)
    reg("has", lambda d, k: k in need_dict(d, "has"))
    reg("keys", lambda d: list(need_dict(d, "keys").keys()))
    reg("print", lambda *xs: print(" ".join(arc_repr(x) for x in xs)))
    reg(
        "whisper",
        lambda *xs: (
            sys.stdout.write(" ".join(arc_repr(x) for x in xs)),
            sys.stdout.flush(),
        )[0],
    )
    reg("read-line", bi_read_line)
    reg("slurp", lambda p: open(need_str(p, "slurp"), "r", encoding="utf-8").read())
    reg("spit", lambda p, s: open(need_str(p, "spit"), "w", encoding="utf-8").write(need_str(s, "spit")))
    reg("era", lambda: int(time.time() * 1000))
    reg("argv", lambda: list(sys.argv))
    reg("entry-args", lambda: list(rest_args))
    reg("root-env", lambda: root)
    reg("apply-fn", lambda f, args: apply_fn(f, need_list(args, "apply-fn")))
    reg("type", arc_type)
    reg("is-tty", lambda: sys.stdout.isatty())
    reg("error", lambda msg: (_ for _ in ()).throw(ArcError(need_str(msg, "error"))))
    return root


def load_file(path, env):
    with open(path, "r", encoding="utf-8") as f:
        src = f.read()
    for form in parse_all(src):
        evaluate(form, env)


def start():
    a = sys.argv[1:]
    if a and a[0] == "--self":
        if len(a) < 2:
            raise ArcError("usage: seed.py --self INTERP.arc ENTRY.arc [args...]")
        interp_path, entry_path, rest = a[1], a[2], a[3:]
    else:
        if not a:
            raise ArcError("usage: seed.py ENTRY.arc [args...] (or --self INTERP ENTRY)")
        interp_path, entry_path, rest = None, a[0], a[1:]

    root = build_root(rest)
    if interp_path is None:
        load_file(os.path.join(ROOT_DIR, "archive", "core.arc"), root)
        load_file(entry_path, root)
    else:
        load_file(interp_path, root)


EXIT = [0]


def run():
    try:
        start()
    except ArcError as e:
        sys.stderr.write("! archive: %s\n" % e)
        if os.environ.get("ARC_TRACEBACK"):
            import traceback
            traceback.print_exc()
        EXIT[0] = 1
    except RecursionError:
        sys.stderr.write("! archive: the strata collapsed (recursion too deep)\n")
        if os.environ.get("ARC_TRACEBACK"):
            import traceback
            tb = traceback.format_exc().split("\n")
            sys.stderr.write("\n".join(tb[-30:]))
        EXIT[0] = 1


if __name__ == "__main__":
    sys.setrecursionlimit(120000)
    try:
        threading.stack_size(256 * 1024 * 1024)
    except (ValueError, RuntimeError):
        pass
    t = threading.Thread(target=run)
    t.start()
    t.join()
    sys.exit(EXIT[0])
