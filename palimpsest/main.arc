;; main.arc — The Palimpsest Engine.
;;
;; An archival system that preserves versions of forgetting. Nothing
;; written here is ever lost: the surface is only the topmost layer of
;; a ledger of deeds, and every erasure leaves a spectral trace —
;; ghost typography — pressed into the vellum. The archivist watches
;; every deed and narrates what was erased, and when. What was erased
;; can be pressed back: recovery is always one rite away.
;;
;; Run it self-hosted (the archive interpreter, written in archive):
;;     ./arc palimpsest/main.arc
;; or directly on the bootstrap seed:
;;     ./arc --fast palimpsest/main.arc

;; ------------------------------------------------------- typography

(stratum DEAD-MARK "\e[2;9m")
(stratum RESET-MARK "\e[0m")

;; ----------------------------------------------------------- vellum
;;
;; A document is a table:
;;   chars   — one table per character: { "ch", "alive", "era" }
;;   ledger  — every deed ever done, in order
;;   cursor  — how many deeds we are peeled back from the surface
;;   path    — the file this ledger was sealed into, if any
;;   plain   — render ghosts as (marks) instead of ANSI dim+strike
;;
;; A deed is a table:
;;   { "kind": "scribe" | "erase" | "recover",
;;     "text": the words the deed touched,
;;     "at":   character indices the deed struck or restored,
;;     "era":  the moment it happened }

(deed new-doc ()
  (dict "chars" (list)
        "ledger" (list)
        "cursor" 0
        "path" nil
        "plain" (not (is-tty))))

(deed scribe-chars (text e)
  (do (stratum cs (list))
      (stratum i 0)
      (while (< i (str-len text))
        (do (stratum cs (push cs (dict "ch" (sub text i (+ i 1))
                                       "alive" true
                                       "era" e)))
            (stratum i (+ i 1))))
      cs))

(deed mark-chars (chars at alive e)
  (do (stratum i 0)
      (while (< i (len at))
        (do (stratum k (nth at i))
            (if (< k (len chars))
                (do (put (nth chars k) "alive" alive)
                    (put (nth chars k) "era" e))
                nil)
            (stratum i (+ i 1))))
      nil))

;; replay rebuilds the vellum from the ledger alone — the ledger is
;; the only truth; the surface is merely its consequence.
(deed replay (ledger cutoff)
  (do (stratum chars (list))
      (stratum i 0)
      (while (< i cutoff)
        (do (stratum d (nth ledger i))
            (stratum kind (get d "kind"))
            (if (= kind "scribe")
                (stratum chars (scribe-chars (get d "text") (get d "era")))
                (if (= kind "erase")
                    (mark-chars chars (get d "at") false (get d "era"))
                    (mark-chars chars (get d "at") true (get d "era"))))
            (stratum i (+ i 1))))
      chars))

(deed refresh (doc)
  (do (put doc "chars" (replay (get doc "ledger")
                               (- (len (get doc "ledger")) (get doc "cursor"))))
      nil))

;; ------------------------------------------------------ ghost work

(deed alive-text (chars)
  (do (stratum out "")
      (stratum i 0)
      (while (< i (len chars))
        (do (stratum c (nth chars i))
            (if (get c "alive")
                (stratum out (cat out (get c "ch")))
                nil)
            (stratum i (+ i 1))))
      out))

(deed erase-doc (doc needle)
  (do (stratum chars (get doc "chars"))
      (stratum hay (alive-text chars))
      (stratum at (find hay needle))
      (if (< at 0)
          (narrate-miss needle)
          (do
            (stratum idxs (list))
            (stratum j 0)
            (stratum k 0)
            (while (< k (len chars))
              (do (stratum c (nth chars k))
                  (if (get c "alive")
                      (do (if (and (>= j at) (< j (+ at (str-len needle))))
                              (stratum idxs (push idxs k))
                              nil)
                          (stratum j (+ j 1)))
                      nil)
                  (stratum k (+ k 1))))
            (stratum e (era))
            (mark-chars chars idxs false e)
            (push (get doc "ledger") (dict "kind" "erase"
                                           "text" needle
                                           "at" idxs
                                           "era" e))
            (narrate-erase needle e)))))

(deed recoverable (chars at needle)
  (do (stratum ok (not (= (len at) 0)))
      (stratum txt "")
      (stratum i 0)
      (while (and (< i (len at)) ok)
        (do (stratum k (nth at i))
            (if (>= k (len chars))
                (stratum ok false)
                (do (stratum c (nth chars k))
                    (if (get c "alive")
                        (stratum ok false)
                        (stratum txt (cat txt (get c "ch"))))))
            (stratum i (+ i 1))))
      (and ok (= txt needle))))

(deed recover-doc (doc needle)
  (do (stratum ledger (get doc "ledger"))
      (stratum chars (get doc "chars"))
      (stratum found nil)
      (stratum i (- (len ledger) 1))
      (while (and (>= i 0) (not found))
        (do (stratum d (nth ledger i))
            (if (and (= (get d "kind") "erase")
                     (or (= needle "") (= (get d "text") needle))
                     (recoverable chars (get d "at") (get d "text")))
                (stratum found d)
                (stratum i (- i 1)))))
      (if found
          (do (stratum e (era))
              (mark-chars chars (get found "at") true e)
              (push ledger (dict "kind" "recover"
                                 "text" (get found "text")
                                 "at" (get found "at")
                                 "era" e))
              (narrate-recover (get found "text")))
          (narrate-nothing))))

(deed peel-doc (doc n)
  (do (stratum depth (len (get doc "ledger")))
      (stratum before (get doc "cursor"))
      (stratum want (if (<= n 0) 0 (+ before n)))
      (if (> want depth) (stratum want depth) nil)
      (stratum moved (- want before))
      (put doc "cursor" want)
      (refresh doc)
      (narrate-peel doc before moved)))

;; ----------------------------------------------------- typography

(deed wrap-run (mode s plain)
  (if (= s "")
      ""
      (if (= mode "dead")
          (if plain
              (cat "(" s ")")
              (cat DEAD-MARK s RESET-MARK))
          s)))

(deed render (chars plain)
  (do (stratum out "")
      (stratum mode "alive")
      (stratum buf "")
      (stratum i 0)
      (while (< i (len chars))
        (do (stratum c (nth chars i))
            (stratum m (if (get c "alive") "alive" "dead"))
            (if (= m mode)
                nil
                (do (stratum out (cat out (wrap-run mode buf plain)))
                    (stratum buf "")
                    (stratum mode m)))
            (stratum buf (cat buf (get c "ch")))
            (stratum i (+ i 1))))
      (cat out (wrap-run mode buf plain))))

(deed show-surface (doc)
  (do (stratum text (render (get doc "chars") (get doc "plain")))
      (print "")
      (print (cat "  " (if (= text "")
                           "(the vellum is blank)"
                           text)))
      (print "")))

(deed ghost-runs (chars)
  (do (stratum runs (list))
      (stratum buf "")
      (stratum e 0)
      (stratum i 0)
      (while (< i (len chars))
        (do (stratum c (nth chars i))
            (if (get c "alive")
                nil
                (do (stratum buf (cat buf (get c "ch")))
                    (stratum e (get c "era"))))
            (if (and (= buf "") (get c "alive"))
                nil
                (if (or (not (get c "alive")))
                    nil
                    (do (push runs (dict "text" buf "era" e))
                        (stratum buf ""))))
            (stratum i (+ i 1))))
      (if (= buf "")
          nil
          (push runs (dict "text" buf "era" e)))
      runs))

;; ------------------------------------------------------ the ledger

(deed join-nums (nums)
  (do (stratum out "")
      (stratum i 0)
      (while (< i (len nums))
        (do (stratum out (if (= i 0)
                             (num->str (nth nums i))
                             (cat out "," (num->str (nth nums i)))))
            (stratum i (+ i 1))))
      out))

(deed parse-nums (s)
  (do (stratum out (list))
      (stratum parts (split s ","))
      (stratum i 0)
      (while (< i (len parts))
        (do (stratum v (str->num (nth parts i)))
            (if v (push out v) nil)
            (stratum i (+ i 1))))
      out))

(deed enc-text (s)
  (do (stratum out "")
      (stratum i 0)
      (while (< i (str-len s))
        (do (stratum c (sub s i (+ i 1)))
            (stratum out
              (if (= c "\\")
                  (cat out "\\\\")
                  (if (= c "|")
                      (cat out "\\p")
                      (if (= c "\n")
                          (cat out "\\n")
                          (cat out c)))))
            (stratum i (+ i 1))))
      out))

(deed unescape-ledger (e)
  (if (= e "n") "\n"
    (if (= e "p") "|"
      (if (= e "\\") "\\"
        e))))

(deed dec-text (s)
  (do (stratum out "")
      (stratum i 0)
      (while (< i (str-len s))
        (do (stratum c (sub s i (+ i 1)))
            (if (= c "\\")
                (do (stratum out (cat out (unescape-ledger (sub s (+ i 1) (+ i 2)))))
                    (stratum i (+ i 2)))
                (do (stratum out (cat out c))
                    (stratum i (+ i 1))))))
      out))

(deed save-doc (doc path)
  (do (stratum ledger (get doc "ledger"))
      (stratum out (cat "palimpsest|1|" (num->str (len ledger)) "\n"))
      (stratum i 0)
      (while (< i (len ledger))
        (do (stratum d (nth ledger i))
            (stratum kind (get d "kind"))
            (stratum line
              (if (= kind "scribe")
                  (cat "S|" (num->str (get d "era")) "|" (enc-text (get d "text")))
                  (cat (if (= kind "erase") "E" "R")
                       "|" (num->str (get d "era"))
                       "|" (enc-text (get d "text"))
                       "|" (join-nums (get d "at")))))
            (stratum out (cat out line "\n"))
            (stratum i (+ i 1))))
      (spit path out)
      (put doc "path" path)
      (print (cat "  the ledger is sealed into " path " — "
                  (num->str (len ledger)) " deed(s) kept beneath the surface."))))

(deed load-ledger (path)
  (do (stratum raw (slurp path))
      (stratum lines (split raw "\n"))
      (stratum ledger (list))
      (stratum ok (and (> (len lines) 0)
                       (>= (find (nth lines 0) "palimpsest|1|") 0)))
      (stratum i 1)
      (while (and ok (< i (len lines)))
        (do (stratum ln (nth lines i))
            (if (= ln "")
                nil
                (do (stratum parts (split ln "|"))
                    (if (< (len parts) 3)
                        (stratum ok false)
                        (do (stratum kind (nth parts 0))
                            (stratum e (str->num (nth parts 1)))
                            (stratum txt (dec-text (nth parts 2)))
                            (if (= kind "S")
                                (push ledger (dict "kind" "scribe"
                                                   "text" txt
                                                   "era" e))
                                (if (= kind "E")
                                    (push ledger (dict "kind" "erase"
                                                       "text" txt
                                                       "era" e
                                                       "at" (parse-nums (nth parts 3))))
                                    (if (= kind "R")
                                        (push ledger (dict "kind" "recover"
                                                           "text" txt
                                                           "era" e
                                                           "at" (parse-nums (nth parts 3))))
                                        (stratum ok false))))))))
            (stratum i (+ i 1))))
      (if ok ledger nil)))

;; ------------------------------------------------------ narration

(deed banner ()
  (do (print "")
      (print "  ==========================================")
      (print "   The Palimpsest Engine")
      (print "   the archive remembers what you would rather forget")
      (print "   type `colophon` for the rites of the archive")
      (print "  ==========================================")
      (print "")))

(deed narrate-scribe (doc replaced)
  (do (stratum n (len (get doc "ledger")))
      (print (cat "  fresh ink across the vellum — deed "
                  (num->str n) " enters the ledger."))
      (if (> replaced 0)
          (print (cat "  the archivist notes: " (num->str replaced)
                      " character(s) of the old surface now lie beneath."))
          (print "  the archivist smooths the blank page."))))

(deed narrate-erase (needle e)
  (print (cat "  the archivist traces the gap where \"" needle "\" stood — "
              "struck out at era " (num->str e) ". the vellum remembers.")))

(deed narrate-miss (needle)
  (print (cat "  the archivist squints: \"" needle
              "\" — no such marking stands upon the surface.")))

(deed narrate-recover (text)
  (print (cat "  \"recovered,\" the archivist murmurs, pressing \"" text
              "\" back into the weave.")))

(deed narrate-nothing ()
  (print "  the archivist finds no such absence waiting to be restored."))

(deed narrate-peel (doc before moved)
  (do (stratum depth (get doc "cursor"))
      (print "")
      (if (= depth 0)
          (do (print "  the archivist smooths the vellum: you stand upon the surface.")
              (show-surface doc))
          (if (> moved 0)
              (do (print (cat "  peeling back " (num->str moved)
                              " deed(s)... beneath the surface:"))
                  (show-surface doc)
                  (print "  (peel 0 returns you to the present.)"))
              (print "  the surface is already before you.")))
      (print "")))

(deed narrate-peeled-refusal ()
  (print "  the archivist stays your hand: you cannot write upon a peeled layer. (peel 0 first.)"))

(deed narrate-unknown (cmd)
  (print (cat "  \"" cmd "\" is not a rite the archivist knows. try `colophon`.")))

(deed narrate-quit ()
  (print "  the archivist snuffs the candle. the archive keeps what it keeps."))

(deed narrate-ghosts (doc)
  (do (print "")
      (print "  the archivist lifts the surface, gently:")
      (stratum runs (ghost-runs (get doc "chars")))
      (if (= (len runs) 0)
          (print "    only clean vellum — nothing spectral lingers.")
          (do (stratum i 0)
              (while (< i (len runs))
                (do (stratum r (nth runs i))
                    (print (cat "    spectral fragment \"" (get r "text")
                                "\" (held since era " (num->str (get r "era")) ")"))
                    (stratum i (+ i 1))))))
      (print "")))

(deed narrate-ledger (doc)
  (do (print "")
      (print "  the archivist unfolds the ledger:")
      (stratum ledger (get doc "ledger"))
      (if (= (len ledger) 0)
          (print "    \"a blank palimpsest,\" the archivist says. \"nothing yet to recount.\"")
          (do (stratum i 0)
              (while (< i (len ledger))
                (do (stratum d (nth ledger i))
                    (stratum kind (get d "kind"))
                    (if (= kind "scribe")
                        (print (cat "    deed " (num->str (+ i 1)) " — inscribed: \""
                                    (get d "text") "\""))
                        (if (= kind "erase")
                            (print (cat "    deed " (num->str (+ i 1)) " — obliterated: \""
                                        (get d "text") "\" (era " (num->str (get d "era")) ")"))
                            (print (cat "    deed " (num->str (+ i 1)) " — restored: \""
                                        (get d "text") "\" (era " (num->str (get d "era")) ")"))))
                    (stratum i (+ i 1))))
              (print (cat "  \"and so the record stands,\" the archivist says, \""
                          (num->str (len ledger)) " deed(s) deep.\""))))
      (print "")))

(deed colophon ()
  (do (print "")
      (print "  the rites of the archive:")
      (print "    scribe <text>     inscribe text across the surface; the old surface sinks beneath")
      (print "    erase <text>      strike text from the surface — it lingers as a ghost")
      (print "    recover [text]    press a ghost back into the weave (the latest, or by name)")
      (print "    peel [n]          peel back n deeds (default 1); peel 0 returns to the surface")
      (print "    ghosts            list every spectral fragment beneath the surface")
      (print "    narrate           the archivist recounts the full ledger")
      (print "    surface           show the surface as it stands, ghosts included")
      (print "    save <file>       seal the ledger into a file")
      (print "    open <file>       unseal a ledger from a file")
      (print "    plain             toggle ghost typography between ANSI and plain marks")
      (print "    colophon          this tablet of instructions")
      (print "    quit              close the archive")
      (print "")))

;; --------------------------------------------------------- rites

(deed cmd-scribe (doc text)
  (if (> (get doc "cursor") 0)
      (narrate-peeled-refusal)
      (do (stratum replaced 0)
          (stratum i 0)
          (while (< i (len (get doc "chars")))
            (do (if (get (nth (get doc "chars") i) "alive")
                    (stratum replaced (+ replaced 1))
                    nil)
                (stratum i (+ i 1))))
          (if (= text "")
              (print "  the archivist waits for words.")
              (do (push (get doc "ledger")
                        (dict "kind" "scribe" "text" text "era" (era)))
                  (put doc "cursor" 0)
                  (refresh doc)
                  (narrate-scribe doc replaced))))))

(deed cmd-erase (doc text)
  (if (> (get doc "cursor") 0)
      (narrate-peeled-refusal)
      (if (= text "")
          (print "  the archivist waits for a marking to strike.")
          (erase-doc doc text))))

(deed cmd-recover (doc text)
  (if (> (get doc "cursor") 0)
      (narrate-peeled-refusal)
      (recover-doc doc text)))

(deed cmd-peel (doc arg)
  (do (stratum n (if (= arg "") 1 (or (str->num arg) 1)))
      (peel-doc doc n)))

(deed cmd-save (doc path)
  (if (= path "")
      (print "  the archivist needs a name for the seal.")
      (save-doc doc path)))

(deed cmd-open (doc path)
  (if (= path "")
      (print "  the archivist needs the name of a sealed ledger.")
      (do (stratum ledger (load-ledger path))
          (if ledger
              (do (put doc "ledger" ledger)
                  (put doc "cursor" 0)
                  (put doc "path" path)
                  (refresh doc)
                  (print (cat "  the archive unseals " path " — "
                              (num->str (len ledger)) " deed(s) restored to the vellum.")))
              (print (cat "  the archivist cannot read " path " as a palimpsest ledger."))))))

(deed cmd-plain (doc)
  (do (put doc "plain" (not (get doc "plain")))
      (print (cat "  ghost typography: "
                  (if (get doc "plain") "plain (erased) marks" "ANSI dim-and-struck spectra")
                  "."))))

;; ----------------------------------------------------- the archive

(deed run-command (doc line)
  (do (stratum line (trim line))
      (if (= line "")
          true
          (do
            (stratum sp (find line " "))
            (stratum cmd (if (< sp 0) line (sub line 0 sp)))
            (stratum arg (if (< sp 0) "" (trim (sub line (+ sp 1) (str-len line)))))
            (if (= cmd "quit")
                (do (narrate-quit) false)
                (if (= cmd "scribe") (do (cmd-scribe doc arg) true)
                  (if (= cmd "erase") (do (cmd-erase doc arg) true)
                    (if (= cmd "recover") (do (cmd-recover doc arg) true)
                      (if (= cmd "peel") (do (cmd-peel doc arg) true)
                        (if (= cmd "ghosts") (do (narrate-ghosts doc) true)
                          (if (= cmd "narrate") (do (narrate-ledger doc) true)
                            (if (= cmd "surface") (do (show-surface doc) true)
                              (if (= cmd "save") (do (cmd-save doc arg) true)
                                (if (= cmd "open") (do (cmd-open doc arg) true)
                                  (if (= cmd "plain") (do (cmd-plain doc) true)
                                    (if (or (= cmd "colophon") (= cmd "help"))
                                        (do (colophon) true)
                                        (do (narrate-unknown cmd) true)))))))))))))))))

(deed repl (doc)
  (do (stratum going true)
      (while going
        (do (whisper (if (> (get doc "cursor") 0)
                         (cat "peel:" (num->str (get doc "cursor")) "> ")
                         "surface> "))
            (stratum line (read-line))
            (if line
                (stratum going (run-command doc line))
                (do (print "")
                    (narrate-quit)
                    (stratum going false)))))
      nil))

(deed main-run ()
  (do (banner)
      (stratum doc (new-doc))
      (stratum args (entry-args))
      (if (> (len args) 0)
          (cmd-open doc (nth args 0))
          nil)
      (repl doc)))

(main-run)
