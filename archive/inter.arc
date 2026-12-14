;; inter.arc — the archive interpreter, written in archive.
;;
;; This is the self-hosted layer: a full reader and evaluator for the
;; archive language, itself written in archive. tools/seed.py wakes it
;; up by supplying the primitive deeds (arithmetic, strings, files,
;; the console); everything above that — tokenizer, reader, special
;; forms, deeds, environments — is defined right here, in archive.
;;
;; Once running, it loads archive/core.arc into its own environment
;; and then evaluates the entry file you named on the command line.

;; ---------------------------------------------------------- scanning

(stratum WS " \t\r\n")
(stratum BREAKS " \t\r\n();\"")

(deed char-at (s i) (sub s i (+ i 1)))

(deed is-break (c) (>= (find BREAKS c) 0))

(deed join-chars (buf)
  (do (stratum out "")
      (stratum i 0)
      (while (< i (len buf))
        (do (stratum out (cat out (nth buf i)))
            (stratum i (+ i 1))))
      out))

(deed reverse (l)
  (do (stratum out (list))
      (stratum i (- (len l) 1))
      (while (>= i 0)
        (do (stratum out (push out (nth l i)))
            (stratum i (- i 1))))
      out))

(deed unescape (e)
  (if (= e "n") "\n"
    (if (= e "t") "\t"
      (if (= e "r") "\r"
        (if (= e "e") "\e"
          e)))))

;; a token is one of:
;;   "(" or ")"                          punctuation
;;   { "str": s }                        a string literal
;;   { "val": v }                        a number, true, false or nil
;;   { "sym": s }                        a symbol

(deed tokenize (src) (tok-loop src 0 (len src) (list)))

(deed tok-loop (src i n acc)
  (if (>= i n)
      acc
      (do
        (stratum c (char-at src i))
        (if (>= (find WS c) 0)
            (tok-loop src (+ i 1) n acc)
            (if (= c ";")
                (tok-loop src (skip-line src (+ i 1) n) n acc)
                (if (= c "(")
                    (tok-loop src (+ i 1) n (push acc "("))
                    (if (= c ")")
                        (tok-loop src (+ i 1) n (push acc ")"))
                        (if (= c "\"")
                            (string-lit src (+ i 1) n (list) acc)
                            (atom-lit src i n (list) acc)))))))))

(deed skip-line (src i n)
  (if (or (>= i n) (= (char-at src i) "\n"))
      (+ i 1)
      (skip-line src (+ i 1) n)))

(deed string-lit (src i n buf acc)
  (if (>= i n)
      (error "unterminated string literal")
      (do
        (stratum c (char-at src i))
        (if (= c "\\")
            (do
              (if (>= (+ i 1) n) (error "unterminated string literal") nil)
              (stratum buf (push buf (unescape (char-at src (+ i 1)))))
              (string-lit src (+ i 2) n buf acc))
            (if (= c "\"")
                (tok-loop src (+ i 1) n (push acc (dict "str" (join-chars buf))))
                (string-lit src (+ i 1) n (push buf c) acc))))))

(deed atom-lit (src i n buf acc)
  (if (or (>= i n) (is-break (char-at src i)))
      (tok-loop src i n (push acc (classify-atom (join-chars buf))))
      (atom-lit src (+ i 1) n (push buf (char-at src i)) acc)))

(deed classify-atom (s)
  (do
    (stratum num (str->num s))
    (if (= s "true")
        (dict "val" true)
        (if (= s "false")
            (dict "val" false)
            (if (= s "nil")
                (dict "val" nil)
                (if num
                    (dict "val" num)
                    (dict "sym" s)))))))

;; ---------------------------------------------------------- reading

(deed parse-all (src)
  (do
    (stratum toks (tokenize src))
    (read-forms toks 0 (len toks) (list))))

(deed form (f next) (dict "form" f "next" next))

(deed read-forms (toks i n acc)
  (if (>= i n)
      acc
      (do
        (stratum r (read-form toks i n))
        (read-forms toks (get r "next") n (push acc (get r "form"))))))

(deed read-form (toks i n)
  (if (>= i n)
      (error "unexpected end of input")
      (do
        (stratum t (nth toks i))
        (if (= t "(")
            (read-list toks (+ i 1) n (list))
            (if (= t ")")
                (error "unexpected )")
                (if (has t "str")
                    (form (get t "str") (+ i 1))
                    (if (has t "val")
                        (form (get t "val") (+ i 1))
                        (form t (+ i 1)))))))))

(deed read-list (toks i n acc)
  (if (>= i n)
      (error "unbalanced ( ... )")
      (if (= (nth toks i) ")")
          (form acc (+ i 1))
          (do
            (stratum r (read-form toks i n))
            (read-list toks (get r "next") n (push acc (get r "form")))))))

;; ------------------------------------------------------ environments

(deed env-child (parent) (dict "__parent__" parent))

(deed env-lookup (env name)
  (if (has env name)
      (get env name)
      (do
        (stratum parent (get env "__parent__"))
        (if parent
            (env-lookup parent name)
            (error (cat "unbound symbol: " name))))))

(deed truthy (v) (if v true false))

;; ------------------------------------------------------- evaluation

(deed sym? (x) (and (= (type x) "dict") (has x "sym")))

(deed deed? (x) (and (= (type x) "dict") (has x "__deed__")))

(deed evaluate (x env)
  (if (sym? x)
      (env-lookup env (get x "sym"))
      (if (= (type x) "list")
          (eval-form x env)
          x)))

(deed eval-form (x env)
  (if (sym? (nth x 0))
      (do
        (stratum name (get (nth x 0) "sym"))
        (if (= name "quote") (nth x 1)
          (if (= name "fn") (mk-deed nil (nth x 1) (slice x 2 (len x)) env)
            (if (= name "if") (eval-if x env)
              (if (= name "do") (eval-body (tail x) env)
                (if (= name "stratum") (eval-stratum x env)
                  (if (= name "deed") (eval-deed x env)
                    (if (= name "let") (eval-let x env)
                      (if (= name "while") (eval-while x env)
                        (if (= name "and") (eval-and (tail x) env)
                          (if (= name "or") (eval-or (tail x) env)
                            (eval-call x env))))))))))))
      (eval-call x env)))

(deed eval-if (x env)
  (if (truthy (evaluate (nth x 1) env))
      (evaluate (nth x 2) env)
      (if (> (len x) 3)
          (evaluate (nth x 3) env)
          nil)))

(deed eval-body (forms env)
  (do
    (stratum r nil)
    (stratum i 0)
    (while (< i (len forms))
      (do (stratum r (evaluate (nth forms i) env))
          (stratum i (+ i 1))))
    r))

(deed eval-stratum (x env)
  (do
    (put env (get (nth x 1) "sym") (evaluate (nth x 2) env))
    nil))

(deed eval-deed (x env)
  (if (sym? (nth x 1))
      (do
        (stratum name (get (nth x 1) "sym"))
        (put env name (mk-deed name (nth x 2) (slice x 3 (len x)) env))
        nil)
      (do
        (stratum head (nth (nth x 1) 0))
        (stratum name (get head "sym"))
        (put env name (mk-deed name (tail (nth x 1)) (slice x 2 (len x)) env))
        nil)))

(deed mk-deed (name params body env)
  (do
    (stratum names (list))
    (stratum i 0)
    (while (< i (len params))
      (do (stratum names (push names (get (nth params i) "sym")))
          (stratum i (+ i 1))))
    (dict "__deed__" true "name" name "params" names "body" body "env" env)))

(deed eval-let (x env)
  (do
    (stratum child (env-child env))
    (stratum binds (nth x 1))
    (stratum i 0)
    (while (< i (len binds))
      (do (stratum b (nth binds i))
          (put child (get (nth b 0) "sym") (evaluate (nth b 1) child))
          (stratum i (+ i 1))))
    (eval-body (slice x 2 (len x)) child)))

(deed eval-while (x env)
  (do
    (stratum r nil)
    (while (truthy (evaluate (nth x 1) env))
      (stratum r (eval-body (slice x 2 (len x)) env)))
    r))

(deed eval-and (fs env)
  (do
    (stratum r true)
    (stratum i 0)
    (stratum n (len fs))
    (while (< i n)
      (do (stratum v (evaluate (nth fs i) env))
          (stratum r v)
          (if (truthy v) (stratum i (+ i 1)) (stratum i n))))
    (if (truthy r) r false)))

(deed eval-or (fs env)
  (do
    (stratum r nil)
    (stratum i 0)
    (stratum n (len fs))
    (stratum done false)
    (while (and (< i n) (not done))
      (do (stratum v (evaluate (nth fs i) env))
          (if (truthy v)
              (do (stratum r v) (stratum done true))
              (stratum i (+ i 1)))))
    r))

(deed eval-call (x env)
  (do
    (stratum f (evaluate (nth x 0) env))
    (stratum args (eval-args (tail x) env (list)))
    (apply-deed f args)))

(deed eval-args (forms env acc)
  (if (= (len forms) 0)
      acc
      (do
        (stratum acc (push acc (evaluate (nth forms 0) env)))
        (eval-args (tail forms) env acc))))

(deed apply-deed (f args)
  (if (deed? f)
      (do
        (stratum e (env-child (get f "env")))
        (bind-params (get f "params") args e)
        (if (get f "name") (put e (get f "name") f) nil)
        (eval-body (get f "body") e))
      (apply-fn f args)))

(deed bind-params (params args e)
  (if (not (= (len params) (len args)))
      (error (cat "deed expects " (num->str (len params))
                  " arg(s), got " (num->str (len args))))
      (do
        (stratum i 0)
        (while (< i (len params))
          (do (put e (nth params i) (nth args i))
              (stratum i (+ i 1)))))))

;; ------------------------------------------------------- bootstrap

(deed eval-forms (forms env)
  (do
    (stratum i 0)
    (while (< i (len forms))
      (do (evaluate (nth forms i) env)
          (stratum i (+ i 1))))))

(deed load-into (env path)
  (eval-forms (parse-all (slurp path)) env))

(stratum GLOBAL (env-child (root-env)))

(load-into GLOBAL "archive/core.arc")

(stratum entry-args (fn () (slice (argv) 4 (len (argv)))))

(load-into GLOBAL (nth (argv) 3))
