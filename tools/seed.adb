------------------------------------------------------------------------------
-- archive seed -- the bootstrap interpreter, grown in Ada.
--
-- The archive language is self-hosted: its real interpreter lives in
-- archive/inter.arc, written in archive itself. This program is only the
-- seed -- the smallest layer of compiled code needed to wake that
-- interpreter up, the way a palimpsest needs one page of vellum beneath
-- every layer of ink.
--
-- Usage:
--   seed ENTRY.arc [args...]               direct mode
--   seed --self INTERP.arc ENTRY.arc ...   self-hosted mode
------------------------------------------------------------------------------

with Ada.Strings.Unbounded;
use  Ada.Strings.Unbounded;
with Ada.Containers.Vectors;
with Ada.Containers.Indefinite_Ordered_Maps;
with Ada.Text_IO;
use  Ada.Text_IO;
with Ada.Streams;
with Ada.Streams.Stream_IO;
with Ada.Calendar;
with Ada.Command_Line;
use  Ada.Command_Line;
with Ada.Directories;
with Ada.Exceptions;
with Interfaces.C;

procedure Seed is

   Archive_Error : exception;

   procedure Raise_Arc (Msg : String);

   type Value;
   type Value_Acc is access Value;

   package Value_Vectors is
      new Ada.Containers.Vectors (Positive, Value_Acc);
   type Vector_Acc is access Value_Vectors.Vector;

   package String_Maps is
      new Ada.Containers.Indefinite_Ordered_Maps (String, Value_Acc);
   type Dict_Acc is access String_Maps.Map;

   type Builtin_Fn is access
      function (Args : Value_Vectors.Vector) return Value_Acc;

   type Closure_Rec is record
      Has_Name : Boolean    := False;
      Name     : Unbounded_String;
      Params   : Vector_Acc := null;
      Forms    : Vector_Acc := null;
      Env      : Value_Acc  := null;
   end record;
   type Closure_Acc is access Closure_Rec;

   type Kind_Kind is
      (K_Nil, K_Bool, K_Num, K_Str, K_Sym, K_List, K_Dict, K_Closure,
       K_Builtin);

   type Value is record
      K      : Kind_Kind    := K_Nil;
      B      : Boolean      := False;
      Is_Int : Boolean      := False;
      I      : Long_Integer := 0;
      F      : Long_Float   := 0.0;
      S      : Unbounded_String;
      L      : Vector_Acc   := null;
      D      : Dict_Acc     := null;
      Clo    : Closure_Acc  := null;
      Fn     : Builtin_Fn   := null;
      Name   : Unbounded_String;
   end record;

   function TS (V : Value_Acc) return String is
      (To_String (V.S));

   function Truthy (V : Value_Acc) return Boolean is
      (V.K /= K_Nil
         and then not (V.K = K_Bool and then not V.B));

   function Num_F (V : Value_Acc) return Long_Float is
      (if V.Is_Int then Long_Float (V.I) else V.F);

   function Trim_Img (S : String) return String is
      J : Natural := S'First;
   begin
      while J <= S'Last and then S (J) = ' ' loop
         J := J + 1;
      end loop;
      return S (J .. S'Last);
   end Trim_Img;

   function Format_Float (X : Long_Float) return String is
      Neg   : constant Boolean := X < 0.0;
      AbsX  : constant Long_Float := abs X;
      IntP  : Long_Integer;
      Frac  : Long_Float;
      Digs  : String (1 .. 12) := (others => '0');
   begin
      begin
         if AbsX >= 1.0e18 then
            return Trim_Img (Long_Float'Image (X));
         end if;
         IntP := Long_Integer (Long_Float'Truncation (AbsX));
         Frac := AbsX - Long_Float (IntP);
      exception
         when others =>
            return Trim_Img (Long_Float'Image (X));
      end;
      for I in 1 .. 12 loop
         Frac := Frac * 10.0;
         declare
            D : Long_Integer := Long_Integer (Long_Float'Truncation (Frac));
         begin
            if D > 9 then
               D := 9;
            end if;
            Digs (I) := Character'Val (48 + Natural (D));
            Frac := Frac - Long_Float (D);
         end;
      end loop;
      if Frac >= 0.5 then
         declare
            Carry : Boolean := True;
         begin
            for I in reverse 1 .. 12 loop
               if Carry then
                  if Digs (I) = '9' then
                     Digs (I) := '0';
                  else
                     Digs (I) := Character'Succ (Digs (I));
                     Carry := False;
                  end if;
               end if;
            end loop;
            if Carry then
               IntP := IntP + 1;
            end if;
         end;
      end if;
      declare
         Last : Natural := 12;
      begin
         while Last > 0 and then Digs (Last) = '0' loop
            Last := Last - 1;
         end loop;
         if Last = 0 then
            return Trim_Img (Long_Integer'Image
              ((if Neg then -IntP else IntP)));
         end if;
         return (if Neg then "-" else "")
           & Trim_Img (Long_Integer'Image (IntP))
           & "." & Digs (1 .. Last);
      end;
   end Format_Float;

   function Num_Str (V : Value_Acc) return String is
   begin
      if V.Is_Int then
         return Trim_Img (Long_Integer'Image (V.I));
      end if;
      if V.F = Long_Float'Truncation (V.F) and then abs (V.F) < 1.0e15 then
         return Trim_Img (Long_Integer'Image (Long_Integer (V.F)));
      end if;
      return Format_Float (V.F);
   end Num_Str;

   function Type_Name (V : Value_Acc) return String is
   begin
      case V.K is
         when K_Nil                   => return "nil";
         when K_Bool                  => return "bool";
         when K_Num                   => return "num";
         when K_Str | K_Sym           => return "str";
         when K_List                  => return "list";
         when K_Dict                  => return "dict";
         when K_Closure | K_Builtin   => return "deed";
      end case;
   end Type_Name;

   function Nil_V return Value_Acc is (new Value'(K => K_Nil, others => <>));

   function Bool_V (B : Boolean) return Value_Acc is
      (new Value'(K => K_Bool, B => B, others => <>));

   function Int_V (I : Long_Integer) return Value_Acc is
      (new Value'(K => K_Num, Is_Int => True, I => I, others => <>));

   function Float_V (F : Long_Float) return Value_Acc is
      (new Value'(K => K_Num, Is_Int => False, F => F, others => <>));

   function Str_V (S : String) return Value_Acc is
      (new Value'(K => K_Str, S => To_Unbounded_String (S), others => <>));

   function Str_V (S : Unbounded_String) return Value_Acc is
      (new Value'(K => K_Str, S => S, others => <>));

   function Sym_V (S : String) return Value_Acc is
      (new Value'(K => K_Sym, S => To_Unbounded_String (S), others => <>));

   function List_V return Value_Acc is
      (new Value'(K => K_List, L => new Value_Vectors.Vector, others => <>));

   function Dict_V return Value_Acc is
      (new Value'(K => K_Dict, D => new String_Maps.Map, others => <>));

   function Val_Eq (A, B : Value_Acc) return Boolean;

   function Repr (V : Value_Acc) return String;

   procedure Raise_Arc (Msg : String) is
   begin
      Ada.Exceptions.Raise_Exception (Archive_Error'Identity, Msg);
   end Raise_Arc;

   function Val_Eq (A, B : Value_Acc) return Boolean is
   begin
      if A.K = K_Nil and B.K = K_Nil then
         return True;
      end if;
      if A.K = K_Bool and B.K = K_Bool then
         return A.B = B.B;
      end if;
      if A.K = K_Num and B.K = K_Num then
         if A.Is_Int and B.Is_Int then
            return A.I = B.I;
         end if;
         return Num_F (A) = Num_F (B);
      end if;
      if (A.K = K_Str or else A.K = K_Sym)
         and then (B.K = K_Str or else B.K = K_Sym)
      then
         return TS (A) = TS (B);
      end if;
      if A.K = K_List and B.K = K_List then
         if Natural (A.L.Length) /= Natural (B.L.Length) then
            return False;
         end if;
         for I in 1 .. Natural (A.L.Length) loop
            if not Val_Eq (A.L.Element (I), B.L.Element (I)) then
               return False;
            end if;
         end loop;
         return True;
      end if;
      if A.K = K_Dict and B.K = K_Dict then
         if Natural (A.D.Length) /= Natural (B.D.Length) then
            return False;
         end if;
         for C in A.D.Iterate loop
            if not B.D.Contains (String_Maps.Key (C))
               or else not Val_Eq (String_Maps.Element (C),
                                   B.D.Element (String_Maps.Key (C)))
            then
               return False;
            end if;
         end loop;
         return True;
      end if;
      return False;
   end Val_Eq;

   function Repr (V : Value_Acc) return String is
   begin
      case V.K is
         when K_Nil =>
            return "nil";
         when K_Bool =>
            return (if V.B then "true" else "false");
         when K_Num =>
            return Num_Str (V);
         when K_Str | K_Sym =>
            return TS (V);
         when K_List =>
            declare
               B : Unbounded_String := To_Unbounded_String ("(");
            begin
               for I in 1 .. Natural (V.L.Length) loop
                  if I > 1 then
                     Append (B, " ");
                  end if;
                  Append (B, Repr (V.L.Element (I)));
               end loop;
               Append (B, ")");
               return To_String (B);
            end;
         when K_Dict =>
            declare
               B     : Unbounded_String := To_Unbounded_String ("{");
               First : Boolean := True;
            begin
               for C in V.D.Iterate loop
                  if not First then
                     Append (B, " ");
                  end if;
                  First := False;
                  Append (B, String_Maps.Key (C) & ": "
                             & Repr (String_Maps.Element (C)));
               end loop;
               Append (B, "}");
               return To_String (B);
            end;
         when K_Closure =>
            return "<deed "
              & (if V.Clo.Has_Name
                 then To_String (V.Clo.Name)
                 else "anonymous") & ">";
         when K_Builtin =>
            return "<builtin "
              & (if Length (V.Name) > 0
                 then To_String (V.Name)
                 else "?") & ">";
      end case;
   end Repr;

   function Is_Ws (C : Character) return Boolean is
      (C = ' ' or else C = ASCII.HT or else C = ASCII.CR
           or else C = ASCII.LF or else C = ASCII.FF or else C = ASCII.VT);

   function Is_Break (C : Character) return Boolean is
      (Is_Ws (C) or else C = '(' or else C = ')' or else C = ';'
           or else C = '"');

   function Escape_Char (C : Character) return Character is
   begin
      case C is
         when 'n'    => return ASCII.LF;
         when 't'    => return ASCII.HT;
         when 'r'    => return ASCII.CR;
         when 'e'    => return Character'Val (16#1B#);
         when others => return C;
      end case;
   end Escape_Char;

   function Classify (S : String) return Value_Acc is
   begin
      if S = "true" then
         return Bool_V (True);
      end if;
      if S = "false" then
         return Bool_V (False);
      end if;
      if S = "nil" then
         return Nil_V;
      end if;
      begin
         return Int_V (Long_Integer'Value (S));
      exception
         when others => null;
      end;
      begin
         return Float_V (Long_Float'Value (S));
      exception
         when others => null;
      end;
      return Sym_V (S);
   end Classify;

   function Tokenize (Src : String) return Value_Vectors.Vector is
      Toks : Value_Vectors.Vector;
      I    : Natural := 1;
      N    : constant Natural := Src'Length;
      Buf  : Unbounded_String;
   begin
      while I <= N loop
         declare
            C : constant Character := Src (I);
         begin
            if Is_Ws (C) then
               I := I + 1;
            elsif C = ';' then
               while I <= N and then Src (I) /= ASCII.LF loop
                  I := I + 1;
               end loop;
            elsif C = '(' or else C = ')' then
               Toks.Append (Sym_V ((1 => C)));
               I := I + 1;
            elsif C = '"' then
               I := I + 1;
               Buf := Null_Unbounded_String;
               loop
                  if I > N then
                     Raise_Arc ("unterminated string literal");
                  end if;
                  exit when Src (I) = '"';
                  if Src (I) = '\' and then I < N then
                     Append (Buf, Escape_Char (Src (I + 1)));
                     I := I + 2;
                  else
                     Append (Buf, Src (I));
                     I := I + 1;
                  end if;
               end loop;
               I := I + 1;
               Toks.Append (Str_V (Buf));
            else
               declare
                  J : constant Natural := I;
               begin
                  while I <= N and then not Is_Break (Src (I)) loop
                     I := I + 1;
                  end loop;
                  Toks.Append (Sym_V (Src (J .. I - 1)));
               end;
            end if;
         end;
      end loop;
      return Toks;
   end Tokenize;

   Parse_Toks : Value_Vectors.Vector;
   Parse_Pos  : Natural := 0;

   function Is_Punct (V : Value_Acc; S : String) return Boolean is
      (V.K = K_Sym and then TS (V) = S);

   procedure Read_Form (V : out Value_Acc);

   procedure Read_Form (V : out Value_Acc) is
   begin
      Parse_Pos := Parse_Pos + 1;
      if Parse_Pos > Natural (Parse_Toks.Length) then
         Raise_Arc ("unexpected end of input");
      end if;
      declare
         T : constant Value_Acc := Parse_Toks.Element (Parse_Pos);
      begin
         if Is_Punct (T, "(") then
            declare
               Item : Value_Acc;
               List : constant Value_Acc := List_V;
            begin
               loop
                  if Parse_Pos >= Natural (Parse_Toks.Length) then
                     Raise_Arc ("unbalanced ( ... )");
                  end if;
                  if Is_Punct (Parse_Toks.Element (Parse_Pos + 1), ")") then
                     Parse_Pos := Parse_Pos + 1;
                     exit;
                  end if;
                  Read_Form (Item);
                  List.L.Append (Item);
               end loop;
               V := List;
            end;
         elsif Is_Punct (T, ")") then
            Raise_Arc ("unexpected )");
         elsif T.K = K_Str then
            V := Str_V (TS (T));
         else
            V := Classify (TS (T));
         end if;
      end;
   end Read_Form;

   function Parse_All (Src : String) return Value_Vectors.Vector is
      Out_V : Value_Vectors.Vector;
      F     : Value_Acc;
   begin
      Parse_Toks := Tokenize (Src);
      Parse_Pos  := 0;
      while Parse_Pos < Natural (Parse_Toks.Length) loop
         Read_Form (F);
         Out_V.Append (F);
      end loop;
      return Out_V;
   end Parse_All;

   function Child_Env (Parent : Value_Acc) return Value_Acc is
      E : constant Value_Acc := Dict_V;
   begin
      E.D.Include ("__parent__", Parent);
      return E;
   end Child_Env;

   function Env_Get (Env : Value_Acc; Name : String) return Value_Acc is
      Cur : Value_Acc := Env;
   begin
      loop
         if Cur.D.Contains (Name) then
            return Cur.D.Element (Name);
         end if;
         declare
            Par : constant Value_Acc := Cur.D.Element ("__parent__");
         begin
            exit when Par.K = K_Nil;
            Cur := Par;
         end;
      end loop;
      Raise_Arc ("unbound symbol: " & Name);
      return Nil_V;
   end Env_Get;

   function Tail_From (V : Value_Vectors.Vector; From : Natural)
      return Value_Vectors.Vector is
      R : Value_Vectors.Vector;
   begin
      for I in From + 1 .. Natural (V.Length) loop
         R.Append (V.Element (I));
      end loop;
      return R;
   end Tail_From;

   function Evaluate (X : Value_Acc; Env : Value_Acc) return Value_Acc;
   function Apply (F : Value_Acc; Args : Value_Vectors.Vector)
      return Value_Acc;
   function Eval_Call (X : Value_Acc; Env : Value_Acc) return Value_Acc;

   function Mk_Closure (Name : String; Params : Value_Acc;
                        Body_V : Value_Vectors.Vector; Env : Value_Acc)
      return Value_Acc is
      C : constant Closure_Acc := new Closure_Rec;
      P : constant Vector_Acc  := new Value_Vectors.Vector;
      B : constant Vector_Acc  := new Value_Vectors.Vector;
   begin
      if Params = null or else Params.K /= K_List then
         Raise_Arc ("deed parameters must be names");
      end if;
      for I in 1 .. Natural (Params.L.Length) loop
         declare
            Pn : constant Value_Acc := Params.L.Element (I);
         begin
            if Pn.K /= K_Sym then
               Raise_Arc ("deed parameters must be names");
            end if;
            P.Append (Str_V (TS (Pn)));
         end;
      end loop;
      for I in 1 .. Natural (Body_V.Length) loop
         B.Append (Body_V.Element (I));
      end loop;
      C.Has_Name := Name'Length > 0;
      C.Name     := To_Unbounded_String (Name);
      C.Params   := P;
      C.Forms    := B;
      C.Env      := Env;
      return new Value'(K => K_Closure, Clo => C, others => <>);
   end Mk_Closure;

   function Eval_Form (X : Value_Acc; Env : Value_Acc; Op : String)
      return Value_Acc is
      N : constant Natural := Natural (X.L.Length);
   begin
      if Op = "quote" then
         if N /= 2 then
            Raise_Arc ("quote expects one form");
         end if;
         return X.L.Element (2);
      elsif Op = "if" then
         if N < 3 then
            Raise_Arc ("if expects (if test then [else])");
         end if;
         if Truthy (Evaluate (X.L.Element (2), Env)) then
            return Evaluate (X.L.Element (3), Env);
         elsif N > 3 then
            return Evaluate (X.L.Element (4), Env);
         else
            return Nil_V;
         end if;
      elsif Op = "do" then
         declare
            R : Value_Acc := Nil_V;
         begin
            for I in 2 .. N loop
               R := Evaluate (X.L.Element (I), Env);
            end loop;
            return R;
         end;
      elsif Op = "stratum" then
         if N /= 3 or else X.L.Element (2).K /= K_Sym then
            Raise_Arc ("stratum expects (stratum name value)");
         end if;
         Env.D.Include (TS (X.L.Element (2)),
                        Evaluate (X.L.Element (3), Env));
         return Nil_V;
      elsif Op = "fn" then
         return Mk_Closure ("", X.L.Element (2), Tail_From (X.L.all, 2), Env);
      elsif Op = "deed" then
         declare
            D_Name   : Unbounded_String;
            Params_V : Value_Vectors.Vector;
            Body_V   : Value_Vectors.Vector;
            Clo      : Value_Acc;
         begin
            if N < 3 then
               Raise_Arc ("deed expects (deed name (params) body...)");
            end if;
            if X.L.Element (2).K = K_Sym then
               if X.L.Element (3).K /= K_List then
                  Raise_Arc ("deed parameters must be names");
               end if;
               D_Name   := X.L.Element (2).S;
               Params_V := Tail_From (X.L.Element (3).L.all, 0);
               Body_V   := Tail_From (X.L.all, 3);
            elsif X.L.Element (2).K = K_List then
               if Natural (X.L.Element (2).L.Length) < 1 then
                  Raise_Arc ("deed expects a name");
               end if;
               D_Name   := X.L.Element (2).L.Element (1).S;
               Params_V := Tail_From (X.L.Element (2).L.all, 1);
               Body_V   := Tail_From (X.L.all, 2);
            else
               Raise_Arc ("deed expects (deed name (params) body...)");
            end if;
            Clo := Mk_Closure (To_String (D_Name), List_V, Body_V, Env);
            Clo.Clo.Params := new Value_Vectors.Vector'(Params_V);
            Env.D.Include (To_String (D_Name), Clo);
            return Nil_V;
         end;
      elsif Op = "let" then
         declare
            Child : constant Value_Acc := Child_Env (Env);
            Bind  : constant Value_Acc := X.L.Element (2);
            R     : Value_Acc := Nil_V;
         begin
            if Bind.K /= K_List then
               Raise_Arc ("let bindings must be a list");
            end if;
            for I in 1 .. Natural (Bind.L.Length) loop
               declare
                  Bnd : constant Value_Acc := Bind.L.Element (I);
               begin
                  if Bnd.K /= K_List or else Natural (Bnd.L.Length) /= 2 then
                     Raise_Arc ("let binding expects (name value)");
                  end if;
                  Child.D.Include (TS (Bnd.L.Element (1)),
                                   Evaluate (Bnd.L.Element (2), Child));
               end;
            end loop;
            for I in 3 .. N loop
               R := Evaluate (X.L.Element (I), Child);
            end loop;
            return R;
         end;
      elsif Op = "while" then
         while Truthy (Evaluate (X.L.Element (2), Env)) loop
            for I in 3 .. N loop
               declare
                  R : constant Value_Acc := Evaluate (X.L.Element (I), Env);
               begin
                  null;
               end;
            end loop;
         end loop;
         return Nil_V;
      elsif Op = "and" then
         declare
            R : Value_Acc := Bool_V (True);
         begin
            for I in 2 .. N loop
               R := Evaluate (X.L.Element (I), Env);
               if not Truthy (R) then
                  return Bool_V (False);
               end if;
            end loop;
            return R;
         end;
      elsif Op = "or" then
         for I in 2 .. N loop
            declare
               R : constant Value_Acc := Evaluate (X.L.Element (I), Env);
            begin
               if Truthy (R) then
                  return R;
               end if;
            end;
         end loop;
         return Bool_V (False);
      else
         return Eval_Call (X, Env);
      end if;
   end Eval_Form;

   function Eval_Call (X : Value_Acc; Env : Value_Acc) return Value_Acc is
      F    : constant Value_Acc := Evaluate (X.L.Element (1), Env);
      Args : Value_Vectors.Vector;
   begin
      for I in 2 .. Natural (X.L.Length) loop
         Args.Append (Evaluate (X.L.Element (I), Env));
      end loop;
      return Apply (F, Args);
   end Eval_Call;

   function Evaluate (X : Value_Acc; Env : Value_Acc) return Value_Acc is
   begin
      case X.K is
         when K_Sym =>
            return Env_Get (Env, TS (X));
         when K_List =>
            if X.L.Is_Empty then
               Raise_Arc ("cannot evaluate the empty form ()");
            end if;
            declare
               Op : constant Value_Acc := X.L.Element (1);
            begin
               if Op.K = K_Sym then
                  return Eval_Form (X, Env, TS (Op));
               end if;
            end;
            return Eval_Call (X, Env);
         when others =>
            return X;
      end case;
   end Evaluate;

   function Apply (F : Value_Acc; Args : Value_Vectors.Vector)
      return Value_Acc is
   begin
      if F.K = K_Closure then
         declare
            C  : constant Closure_Acc := F.Clo;
            E  : constant Value_Acc := Child_Env (C.Env);
            R  : Value_Acc := Nil_V;
            Nm : constant String :=
              (if C.Has_Name then To_String (C.Name) else "anonymous");
         begin
            if Natural (Args.Length) /= Natural (C.Params.Length) then
               Raise_Arc ("deed " & Nm & " expects "
                 & Trim_Img (Natural (C.Params.Length)'Image)
                 & " arg(s), got " & Trim_Img (Natural (Args.Length)'Image));
            end if;
            for I in 1 .. Natural (C.Params.Length) loop
               E.D.Include (TS (C.Params.Element (I)), Args.Element (I));
            end loop;
            if C.Has_Name then
               E.D.Include (Nm, F);
            end if;
            for I in 1 .. Natural (C.Forms.Length) loop
               R := Evaluate (C.Forms.Element (I), E);
            end loop;
            return R;
         end;
      elsif F.K = K_Dict and then F.D.Contains ("__closure__") then
         declare
            F_Env    : constant Value_Acc := F.D.Element ("env");
            F_Params : constant Value_Acc := F.D.Element ("params");
            F_Body   : constant Value_Acc := F.D.Element ("body");
            F_Name   : Value_Acc := Nil_V;
            E        : constant Value_Acc := Child_Env (F_Env);
            R        : Value_Acc := Nil_V;
            Nm       : Unbounded_String := To_Unbounded_String ("anonymous");
         begin
            if F.D.Contains ("name") then
               F_Name := F.D.Element ("name");
            end if;
            if F_Name.K = K_Str or F_Name.K = K_Sym then
               Nm := F_Name.S;
            end if;
            if F_Params.K /= K_List or else F_Body.K /= K_List then
               Raise_Arc ("malformed deed: " & Repr (F));
            end if;
            if Natural (Args.Length) /= Natural (F_Params.L.Length) then
               Raise_Arc ("deed " & To_String (Nm) & " expects "
                 & Trim_Img (Natural (F_Params.L.Length)'Image)
                 & " arg(s), got " & Trim_Img (Natural (Args.Length)'Image));
            end if;
            for I in 1 .. Natural (F_Params.L.Length) loop
               E.D.Include (TS (F_Params.L.Element (I)), Args.Element (I));
            end loop;
            if Length (Nm) > 0 then
               E.D.Include (To_String (Nm), F);
            end if;
            for I in 1 .. Natural (F_Body.L.Length) loop
               R := Evaluate (F_Body.L.Element (I), E);
            end loop;
            return R;
         end;
      elsif F.K = K_Builtin then
         return F.Fn (Args);
      else
         Raise_Arc ("not a deed: " & Repr (F));
         return Nil_V;
      end if;
   end Apply;

   type Num_Acc is record
      IsF : Boolean      := False;
      I   : Long_Integer := 0;
      F   : Long_Float   := 0.0;
   end record;

   function Acc_Value (A : Num_Acc) return Value_Acc is
      (if A.IsF then Float_V (A.F) else Int_V (A.I));

   procedure Take_Num (A : out Num_Acc; V : Value_Acc; Who : String) is
   begin
      if V.K /= K_Num then
         Raise_Arc (Who & " expects a number, got " & Type_Name (V));
      end if;
      if V.Is_Int then
         A := (IsF => False, I => V.I, F => 0.0);
      else
         A := (IsF => True, I => 0, F => V.F);
      end if;
   end Take_Num;

   procedure Add_Num (A : in out Num_Acc; V : Value_Acc; Who : String) is
   begin
      if V.K /= K_Num then
         Raise_Arc (Who & " expects a number, got " & Type_Name (V));
      end if;
      if A.IsF then
         A.F := A.F + Num_F (V);
      elsif V.Is_Int then
         A.I := A.I + V.I;
      else
         A.F  := Long_Float (A.I) + V.F;
         A.IsF := True;
      end if;
   end Add_Num;

   procedure Mul_Num (A : in out Num_Acc; V : Value_Acc; Who : String) is
   begin
      if V.K /= K_Num then
         Raise_Arc (Who & " expects a number, got " & Type_Name (V));
      end if;
      if A.IsF then
         A.F := A.F * Num_F (V);
      elsif V.Is_Int then
         A.I := A.I * V.I;
      else
         A.F  := Long_Float (A.I) * V.F;
         A.IsF := True;
      end if;
   end Mul_Num;

   function Compare_Values (A, B : Value_Acc; Who : String) return Integer is
   begin
      if A.K = K_Num and B.K = K_Num then
         if A.Is_Int and B.Is_Int then
            if A.I < B.I then
               return -1;
            elsif A.I > B.I then
               return 1;
            else
               return 0;
            end if;
         end if;
         if Num_F (A) < Num_F (B) then
            return -1;
         elsif Num_F (A) > Num_F (B) then
            return 1;
         else
            return 0;
         end if;
      elsif (A.K = K_Str or else A.K = K_Sym)
         and then (B.K = K_Str or else B.K = K_Sym)
      then
         if TS (A) < TS (B) then
            return -1;
         elsif TS (A) > TS (B) then
            return 1;
         else
            return 0;
         end if;
      else
         Raise_Arc (Who & " cannot compare " & Type_Name (A)
           & " and " & Type_Name (B));
         return 0;
      end if;
   end Compare_Values;

   procedure Check_Args (Args : Value_Vectors.Vector; N : Natural;
                         Who : String) is
   begin
      if Natural (Args.Length) /= N then
         Raise_Arc (Who & " expects " & Trim_Img (N'Image)
           & " arg(s), got " & Trim_Img (Natural (Args.Length)'Image));
      end if;
   end Check_Args;

   function Need_Str (V : Value_Acc; Who : String) return String is
   begin
      if V.K /= K_Str and V.K /= K_Sym then
         Raise_Arc (Who & " expects a string, got " & Type_Name (V));
      end if;
      return TS (V);
   end Need_Str;

   function Need_Int (V : Value_Acc; Who : String) return Long_Integer is
   begin
      if V.K /= K_Num or else not V.Is_Int then
         Raise_Arc (Who & " expects an integer, got " & Type_Name (V));
      end if;
      return V.I;
   end Need_Int;

   function Need_List (V : Value_Acc; Who : String) return Value_Acc is
   begin
      if V.K /= K_List then
         Raise_Arc (Who & " expects a list, got " & Type_Name (V));
      end if;
      return V;
   end Need_List;

   function Need_Dict (V : Value_Acc; Who : String) return Value_Acc is
   begin
      if V.K /= K_Dict then
         Raise_Arc (Who & " expects a table, got " & Type_Name (V));
      end if;
      return V;
   end Need_Dict;

   function Clamp_Idx (X, Hi : Long_Integer) return Long_Integer is
      (if X < 0 then 0 elsif X > Hi then Hi else X);

   function Slice_Str (S : String; A, B : Long_Integer) return String is
      Len : constant Long_Integer := Long_Integer (S'Length);
      Lo  : Long_Integer := A;
      Hi  : Long_Integer := B;
   begin
      if Lo < 0 then
         Lo := Lo + Len;
      end if;
      if Hi < 0 then
         Hi := Hi + Len;
      end if;
      Lo := Clamp_Idx (Lo, Len);
      Hi := Clamp_Idx (Hi, Len);
      if Hi <= Lo then
         return "";
      end if;
      return S (Natural (Lo) + 1 .. Natural (Hi));
   end Slice_Str;

   function Find_From (S : String; Sub : String; From : Positive)
      return Natural is
   begin
      if Sub'Length = 0 then
         return 1;
      end if;
      if S'Length < Sub'Length then
         return 0;
      end if;
      if From + Sub'Length - 1 > S'Length then
         return 0;
      end if;
      for I in From .. S'Length - Sub'Length + 1 loop
         if S (I .. I + Sub'Length - 1) = Sub then
            return I;
         end if;
      end loop;
      return 0;
   end Find_From;

   function Join_Repr (Args : Value_Vectors.Vector) return String is
      B : Unbounded_String;
   begin
      for I in 1 .. Natural (Args.Length) loop
         if I > 1 then
            Append (B, " ");
         end if;
         Append (B, Repr (Args.Element (I)));
      end loop;
      return To_String (B);
   end Join_Repr;

   function Isatty (Fd : Interfaces.C.int) return Interfaces.C.int;
   pragma Import (C, Isatty, "isatty");

   use type Interfaces.C.int;

   use type Ada.Calendar.Time;

   Epoch : constant Ada.Calendar.Time :=
      Ada.Calendar.Time_Of (1970, 1, 1, 0.0);

   function Era_Val return Long_Integer is
      D : constant Duration := Ada.Calendar.Clock - Epoch;
   begin
      return Long_Integer (Long_Float (D) * 1000.0);
   end Era_Val;

   Root_Val   : Value_Acc := null;
   Entry_Rest : Value_Vectors.Vector;

   function Slurp_File (P : String) return String is
      F      : Ada.Streams.Stream_IO.File_Type;
      Opened : Boolean := False;
   begin
      Ada.Streams.Stream_IO.Open (F, Ada.Streams.Stream_IO.In_File, P);
      Opened := True;
      declare
         Sz   : constant Ada.Streams.Stream_Element_Offset :=
                  Ada.Streams.Stream_Element_Offset
                    (Ada.Streams.Stream_IO.Size (F));
         B    : Ada.Streams.Stream_Element_Array (1 .. Sz);
         Last : Ada.Streams.Stream_Element_Offset;
      begin
         Ada.Streams.Stream_IO.Read (F, B, Last);
         Ada.Streams.Stream_IO.Close (F);
         declare
            S : String (1 .. Natural (Last));
         begin
            for I in 1 .. Last loop
               S (Natural (I)) :=
                 Character'Val (Ada.Streams.Stream_Element'Pos (B (I)));
            end loop;
            return S;
         end;
      end;
   exception
      when Archive_Error =>
         raise;
      when others =>
         if Opened then
            begin
               Ada.Streams.Stream_IO.Close (F);
            exception
               when others => null;
            end;
         end if;
         Raise_Arc ("slurp: cannot read " & P);
         return "";
   end Slurp_File;

   function Bi_Plus (Args : Value_Vectors.Vector) return Value_Acc is
      A : Num_Acc := (IsF => False, I => 0, F => 0.0);
   begin
      for I in 1 .. Natural (Args.Length) loop
         if I = 1 then
            Take_Num (A, Args.Element (1), "+");
         else
            Add_Num (A, Args.Element (I), "+");
         end if;
      end loop;
      return Acc_Value (A);
   end Bi_Plus;

   function Bi_Minus (Args : Value_Vectors.Vector) return Value_Acc is
      A : Num_Acc;
      V : Value_Acc;
   begin
      if Natural (Args.Length) = 0 then
         Raise_Arc ("- expects at least 1 arg(s), got 0");
      end if;
      Take_Num (A, Args.Element (1), "-");
      if Natural (Args.Length) = 1 then
         if A.IsF then
            return Float_V (-A.F);
         else
            return Int_V (-A.I);
         end if;
      end if;
      for I in 2 .. Natural (Args.Length) loop
         V := Args.Element (I);
         if V.K /= K_Num then
            Raise_Arc ("- expects a number, got " & Type_Name (V));
         end if;
         if A.IsF then
            A.F := A.F - Num_F (V);
         elsif V.Is_Int then
            A.I := A.I - V.I;
         else
            A.F  := Long_Float (A.I) - V.F;
            A.IsF := True;
         end if;
      end loop;
      return Acc_Value (A);
   end Bi_Minus;

   function Bi_Times (Args : Value_Vectors.Vector) return Value_Acc is
      A : Num_Acc := (IsF => False, I => 1, F => 0.0);
   begin
      for I in 1 .. Natural (Args.Length) loop
         Mul_Num (A, Args.Element (I), "*");
      end loop;
      return Acc_Value (A);
   end Bi_Times;

   function Bi_Div (Args : Value_Vectors.Vector) return Value_Acc is
      A, B : Value_Acc;
   begin
      Check_Args (Args, 2, "/");
      A := Args.Element (1);
      B := Args.Element (2);
      if A.K /= K_Num or B.K /= K_Num then
         Raise_Arc ("/ expects a number, got "
           & (if A.K /= K_Num then Type_Name (A) else Type_Name (B)));
      end if;
      if Num_F (B) = 0.0 then
         Raise_Arc ("division by zero");
      end if;
      if A.Is_Int and then B.Is_Int and then A.I mod B.I = 0 then
         return Int_V (A.I / B.I);
      end if;
      return Float_V (Num_F (A) / Num_F (B));
   end Bi_Div;

   function Bi_Mod (Args : Value_Vectors.Vector) return Value_Acc is
      A, B : Value_Acc;
   begin
      Check_Args (Args, 2, "%");
      A := Args.Element (1);
      B := Args.Element (2);
      if A.K /= K_Num or B.K /= K_Num then
         Raise_Arc ("% expects a number, got "
           & (if A.K /= K_Num then Type_Name (A) else Type_Name (B)));
      end if;
      if Num_F (B) = 0.0 then
         Raise_Arc ("modulo by zero");
      end if;
      if A.Is_Int and B.Is_Int then
         return Int_V (A.I mod B.I);
      end if;
      declare
         Q : constant Long_Float :=
           Long_Float'Floor (Num_F (A) / Num_F (B));
      begin
         return Float_V (Num_F (A) - Num_F (B) * Q);
      end;
   end Bi_Mod;

   function Bi_Eq (Args : Value_Vectors.Vector) return Value_Acc is
   begin
      Check_Args (Args, 2, "=");
      return Bool_V (Val_Eq (Args.Element (1), Args.Element (2)));
   end Bi_Eq;

   function Bi_Ne (Args : Value_Vectors.Vector) return Value_Acc is
   begin
      Check_Args (Args, 2, "!=");
      return Bool_V (not Val_Eq (Args.Element (1), Args.Element (2)));
   end Bi_Ne;

   function Bi_Lt (Args : Value_Vectors.Vector) return Value_Acc is
   begin
      Check_Args (Args, 2, "<");
      return Bool_V (Compare_Values (Args.Element (1), Args.Element (2), "<") = -1);
   end Bi_Lt;

   function Bi_Gt (Args : Value_Vectors.Vector) return Value_Acc is
   begin
      Check_Args (Args, 2, ">");
      return Bool_V (Compare_Values (Args.Element (1), Args.Element (2), ">") = 1);
   end Bi_Gt;

   function Bi_Le (Args : Value_Vectors.Vector) return Value_Acc is
   begin
      Check_Args (Args, 2, "<=");
      return Bool_V (Compare_Values (Args.Element (1), Args.Element (2), "<=") /= 1);
   end Bi_Le;

   function Bi_Ge (Args : Value_Vectors.Vector) return Value_Acc is
   begin
      Check_Args (Args, 2, ">=");
      return Bool_V (Compare_Values (Args.Element (1), Args.Element (2), ">=") /= -1);
   end Bi_Ge;

   function Bi_Not (Args : Value_Vectors.Vector) return Value_Acc is
   begin
      Check_Args (Args, 1, "not");
      return Bool_V (not Truthy (Args.Element (1)));
   end Bi_Not;

   function Bi_List (Args : Value_Vectors.Vector) return Value_Acc is
      L : constant Value_Acc := List_V;
   begin
      for I in 1 .. Natural (Args.Length) loop
         L.L.Append (Args.Element (I));
      end loop;
      return L;
   end Bi_List;

   function Bi_Cons (Args : Value_Vectors.Vector) return Value_Acc is
      L : Value_Acc;
      R : constant Value_Acc := List_V;
   begin
      Check_Args (Args, 2, "cons");
      L := Need_List (Args.Element (2), "cons");
      R.L.Append (Args.Element (1));
      for I in 1 .. Natural (L.L.Length) loop
         R.L.Append (L.L.Element (I));
      end loop;
      return R;
   end Bi_Cons;

   function Bi_Head (Args : Value_Vectors.Vector) return Value_Acc is
      L : Value_Acc;
   begin
      Check_Args (Args, 1, "head");
      L := Need_List (Args.Element (1), "head");
      if Natural (L.L.Length) = 0 then
         Raise_Arc ("head: empty list");
      end if;
      return L.L.Element (1);
   end Bi_Head;

   function Bi_Tail (Args : Value_Vectors.Vector) return Value_Acc is
      L : Value_Acc;
      R : constant Value_Acc := List_V;
   begin
      Check_Args (Args, 1, "tail");
      L := Need_List (Args.Element (1), "tail");
      for I in 2 .. Natural (L.L.Length) loop
         R.L.Append (L.L.Element (I));
      end loop;
      return R;
   end Bi_Tail;

   function Bi_Len (Args : Value_Vectors.Vector) return Value_Acc is
      V : Value_Acc;
   begin
      Check_Args (Args, 1, "len");
      V := Args.Element (1);
      case V.K is
         when K_List         => return Int_V (Long_Integer (V.L.Length));
         when K_Str | K_Sym  => return Int_V (Long_Integer (Length (V.S)));
         when K_Dict         => return Int_V (Long_Integer (V.D.Length));
         when others         =>
            Raise_Arc ("len expects a list or string, got " & Type_Name (V));
      end case;
      return Nil_V;
   end Bi_Len;

   function Bi_Nth (Args : Value_Vectors.Vector) return Value_Acc is
      L   : Value_Acc;
      Idx : Long_Integer;
   begin
      Check_Args (Args, 2, "nth");
      L := Args.Element (1);
      if L.K /= K_List then
         Raise_Arc ("nth expects a list, got " & Type_Name (L));
      end if;
      Idx := Need_Int (Args.Element (2), "nth");
      if Idx < 0 or else Idx >= Long_Integer (L.L.Length) then
         Raise_Arc ("nth: index " & Trim_Img (Long_Integer'Image (Idx))
           & " outside a list of " & Trim_Img (Natural (L.L.Length)'Image));
      end if;
      return L.L.Element (Natural (Idx) + 1);
   end Bi_Nth;

   function Bi_Push (Args : Value_Vectors.Vector) return Value_Acc is
      L : Value_Acc;
   begin
      Check_Args (Args, 2, "push");
      L := Need_List (Args.Element (1), "push");
      L.L.Append (Args.Element (2));
      return L;
   end Bi_Push;

   function Bi_Set_Nth (Args : Value_Vectors.Vector) return Value_Acc is
      L   : Value_Acc;
      Idx : Long_Integer;
   begin
      Check_Args (Args, 3, "set-nth");
      L := Need_List (Args.Element (1), "set-nth");
      Idx := Need_Int (Args.Element (2), "set-nth");
      if Idx < 0 or else Idx >= Long_Integer (L.L.Length) then
         Raise_Arc ("set-nth: index " & Trim_Img (Long_Integer'Image (Idx))
           & " outside a list of " & Trim_Img (Natural (L.L.Length)'Image));
      end if;
      L.L.Replace_Element (Natural (Idx) + 1, Args.Element (3));
      return L;
   end Bi_Set_Nth;

   function Bi_Slice (Args : Value_Vectors.Vector) return Value_Acc is
      V  : Value_Acc;
      A  : Long_Integer;
      B  : Long_Integer;
      R  : Value_Acc;
      Lo, Hi : Long_Integer;
   begin
      Check_Args (Args, 3, "slice");
      V := Args.Element (1);
      A := Need_Int (Args.Element (2), "slice");
      B := Need_Int (Args.Element (3), "slice");
      if V.K = K_List then
         declare
            Len : constant Long_Integer := Long_Integer (V.L.Length);
         begin
            Lo := A;
            Hi := B;
            if Lo < 0 then
               Lo := Lo + Len;
            end if;
            if Hi < 0 then
               Hi := Hi + Len;
            end if;
            Lo := Clamp_Idx (Lo, Len);
            Hi := Clamp_Idx (Hi, Len);
            R := List_V;
            if Hi > Lo then
               for I in Natural (Lo) + 1 .. Natural (Hi) loop
                  R.L.Append (V.L.Element (I));
               end loop;
            end if;
            return R;
         end;
      elsif V.K = K_Str or V.K = K_Sym then
         return Str_V (Slice_Str (TS (V), A, B));
      else
         Raise_Arc ("slice expects a list or string, got " & Type_Name (V));
         return Nil_V;
      end if;
   end Bi_Slice;

   function Bi_Cat (Args : Value_Vectors.Vector) return Value_Acc is
      B : Unbounded_String;
   begin
      for I in 1 .. Natural (Args.Length) loop
         Append (B, Need_Str (Args.Element (I), "cat"));
      end loop;
      return Str_V (B);
   end Bi_Cat;

   function Bi_Str_Len (Args : Value_Vectors.Vector) return Value_Acc is
   begin
      Check_Args (Args, 1, "str-len");
      return Int_V (Long_Integer (Need_Str (Args.Element (1), "str-len")'Length));
   end Bi_Str_Len;

   function Bi_Sub (Args : Value_Vectors.Vector) return Value_Acc is
   begin
      Check_Args (Args, 3, "sub");
      return Str_V (Slice_Str (Need_Str (Args.Element (1), "sub"),
                               Need_Int (Args.Element (2), "sub"),
                               Need_Int (Args.Element (3), "sub")));
   end Bi_Sub;

   function Bi_Split (Args : Value_Vectors.Vector) return Value_Acc is
      S     : constant String := Need_Str (Args.Element (1), "split");
      Sep   : constant String := Need_Str (Args.Element (2), "split");
      R     : constant Value_Acc := List_V;
      Pos   : Positive := 1;
      F     : Natural;
   begin
      if Sep'Length = 0 then
         Raise_Arc ("split: separator may not be empty");
      end if;
      loop
         F := Find_From (S, Sep, Pos);
         exit when F = 0;
         R.L.Append (Str_V (S (Pos .. F - 1)));
         Pos := F + Sep'Length;
      end loop;
      R.L.Append (Str_V (S (Pos .. S'Length)));
      return R;
   end Bi_Split;

   function Bi_Find (Args : Value_Vectors.Vector) return Value_Acc is
      S   : constant String := Need_Str (Args.Element (1), "find");
      Sub : constant String := Need_Str (Args.Element (2), "find");
      F   : Natural;
   begin
      Check_Args (Args, 2, "find");
      F := Find_From (S, Sub, 1);
      return Int_V ((if F = 0 then -1 else Long_Integer (F - 1)));
   end Bi_Find;

   function Bi_Upper (Args : Value_Vectors.Vector) return Value_Acc is
      R : String := Need_Str (Args.Element (1), "upper");
   begin
      Check_Args (Args, 1, "upper");
      for I in R'Range loop
         if R (I) in 'a' .. 'z' then
            R (I) := Character'Val (Character'Pos (R (I)) - 32);
         end if;
      end loop;
      return Str_V (R);
   end Bi_Upper;

   function Bi_Lower (Args : Value_Vectors.Vector) return Value_Acc is
      R : String := Need_Str (Args.Element (1), "lower");
   begin
      Check_Args (Args, 1, "lower");
      for I in R'Range loop
         if R (I) in 'A' .. 'Z' then
            R (I) := Character'Val (Character'Pos (R (I)) + 32);
         end if;
      end loop;
      return Str_V (R);
   end Bi_Lower;

   function Bi_Trim (Args : Value_Vectors.Vector) return Value_Acc is
      S : constant String := Need_Str (Args.Element (1), "trim");
      A, B : Natural;
   begin
      Check_Args (Args, 1, "trim");
      A := 1;
      B := S'Length;
      while A <= B and then Is_Ws (S (A)) loop
         A := A + 1;
      end loop;
      while B >= A and then Is_Ws (S (B)) loop
         B := B - 1;
      end loop;
      return Str_V (S (A .. B));
   end Bi_Trim;

   function Bi_Num_Str (Args : Value_Vectors.Vector) return Value_Acc is
      V : Value_Acc;
   begin
      Check_Args (Args, 1, "num->str");
      V := Args.Element (1);
      if V.K /= K_Num then
         Raise_Arc ("num->str expects a number, got " & Type_Name (V));
      end if;
      return Str_V (Num_Str (V));
   end Bi_Num_Str;

   function Bi_Str_Num (Args : Value_Vectors.Vector) return Value_Acc is
      S : constant String := Need_Str (Args.Element (1), "str->num");
   begin
      Check_Args (Args, 1, "str->num");
      begin
         return Int_V (Long_Integer'Value (S));
      exception
         when others => null;
      end;
      begin
         return Float_V (Long_Float'Value (S));
      exception
         when others => null;
      end;
      return Nil_V;
   end Bi_Str_Num;

   function Bi_Dict (Args : Value_Vectors.Vector) return Value_Acc is
      D : constant Value_Acc := Dict_V;
      I : Natural := 1;
   begin
      while I + 1 <= Natural (Args.Length) loop
         D.D.Include (Need_Str (Args.Element (I), "dict"),
                      Args.Element (I + 1));
         I := I + 2;
      end loop;
      return D;
   end Bi_Dict;

   function Bi_Get (Args : Value_Vectors.Vector) return Value_Acc is
      D : Value_Acc;
      K : constant String := Need_Str (Args.Element (2), "get");
   begin
      D := Need_Dict (Args.Element (1), "get");
      if D.D.Contains (K) then
         return D.D.Element (K);
      end if;
      if Natural (Args.Length) >= 3 then
         return Args.Element (3);
      end if;
      return Nil_V;
   end Bi_Get;

   function Bi_Put (Args : Value_Vectors.Vector) return Value_Acc is
      D : Value_Acc;
   begin
      Check_Args (Args, 3, "put");
      D := Need_Dict (Args.Element (1), "put");
      D.D.Include (Need_Str (Args.Element (2), "put"), Args.Element (3));
      return D;
   end Bi_Put;

   function Bi_Has (Args : Value_Vectors.Vector) return Value_Acc is
      D : Value_Acc;
   begin
      Check_Args (Args, 2, "has");
      D := Need_Dict (Args.Element (1), "has");
      return Bool_V (D.D.Contains (Need_Str (Args.Element (2), "has")));
   end Bi_Has;

   function Bi_Keys (Args : Value_Vectors.Vector) return Value_Acc is
      D : Value_Acc;
      L : constant Value_Acc := List_V;
   begin
      Check_Args (Args, 1, "keys");
      D := Need_Dict (Args.Element (1), "keys");
      for C in D.D.Iterate loop
         L.L.Append (Str_V (String_Maps.Key (C)));
      end loop;
      return L;
   end Bi_Keys;

   function Bi_Print (Args : Value_Vectors.Vector) return Value_Acc is
   begin
      Put_Line (Standard_Output, Join_Repr (Args));
      return Nil_V;
   end Bi_Print;

   function Bi_Whisper (Args : Value_Vectors.Vector) return Value_Acc is
      S : constant String := Join_Repr (Args);
   begin
      Put (Standard_Output, S);
      Flush (Standard_Output);
      return Str_V (S);
   end Bi_Whisper;

   function Bi_Read_Line (Args : Value_Vectors.Vector) return Value_Acc is
      Line : String (1 .. 8192);
      Last : Natural;
      Buf  : Unbounded_String;
   begin
      loop
         if End_Of_File (Standard_Input) then
            if Length (Buf) = 0 then
               return Nil_V;
            end if;
            exit;
         end if;
         Get_Line (Standard_Input, Line, Last);
         Append (Buf, Line (1 .. Last));
         exit when Last < Line'Last;
      end loop;
      return Str_V (Buf);
   end Bi_Read_Line;

   function Bi_Slurp (Args : Value_Vectors.Vector) return Value_Acc is
   begin
      Check_Args (Args, 1, "slurp");
      return Str_V (Slurp_File (Need_Str (Args.Element (1), "slurp")));
   end Bi_Slurp;

   function Bi_Spit (Args : Value_Vectors.Vector) return Value_Acc is
      P      : constant String := Need_Str (Args.Element (1), "spit");
      S      : constant String := Need_Str (Args.Element (2), "spit");
      F      : Ada.Streams.Stream_IO.File_Type;
      Opened : Boolean := False;
   begin
      Ada.Streams.Stream_IO.Create (F, Ada.Streams.Stream_IO.Out_File, P);
      Opened := True;
      for I in S'Range loop
         Ada.Streams.Stream_IO.Write
           (F,
            Ada.Streams.Stream_Element_Array'(1 => Ada.Streams.Stream_Element'Val
              (Character'Pos (S (I)))));
      end loop;
      Ada.Streams.Stream_IO.Close (F);
      return Nil_V;
   exception
      when others =>
         if Opened then
            begin
               Ada.Streams.Stream_IO.Close (F);
            exception
               when others => null;
            end;
         end if;
         Raise_Arc ("spit: cannot write " & P);
         return Nil_V;
   end Bi_Spit;

   function Bi_Era (Args : Value_Vectors.Vector) return Value_Acc is
   begin
      return Int_V (Era_Val);
   end Bi_Era;

   function Bi_Argv (Args : Value_Vectors.Vector) return Value_Acc is
      L : constant Value_Acc := List_V;
   begin
      L.L.Append (Str_V (Command_Name));
      for I in 1 .. Argument_Count loop
         L.L.Append (Str_V (Argument (I)));
      end loop;
      return L;
   end Bi_Argv;

   function Bi_Entry_Args (Args : Value_Vectors.Vector) return Value_Acc is
      L : constant Value_Acc := List_V;
   begin
      for I in 1 .. Natural (Entry_Rest.Length) loop
         L.L.Append (Entry_Rest.Element (I));
      end loop;
      return L;
   end Bi_Entry_Args;

   function Bi_Root_Env (Args : Value_Vectors.Vector) return Value_Acc is
   begin
      return Root_Val;
   end Bi_Root_Env;

   function Bi_Apply_Fn (Args : Value_Vectors.Vector) return Value_Acc is
      F : constant Value_Acc := Args.Element (1);
      L : Value_Acc;
   begin
      Check_Args (Args, 2, "apply-fn");
      L := Need_List (Args.Element (2), "apply-fn");
      return Apply (F, L.L.all);
   end Bi_Apply_Fn;

   function Bi_Type (Args : Value_Vectors.Vector) return Value_Acc is
   begin
      Check_Args (Args, 1, "type");
      return Str_V (Type_Name (Args.Element (1)));
   end Bi_Type;

   function Bi_Is_Tty (Args : Value_Vectors.Vector) return Value_Acc is
   begin
      return Bool_V (Isatty (1) = 1);
   end Bi_Is_Tty;

   function Bi_Error (Args : Value_Vectors.Vector) return Value_Acc is
   begin
      Check_Args (Args, 1, "error");
      Raise_Arc (Need_Str (Args.Element (1), "error"));
      return Nil_V;
   end Bi_Error;

   function New_Builtin (B_Name : String; B_Fn : Builtin_Fn)
      return Value_Acc is
      (new Value'(K => K_Builtin, Fn => B_Fn,
                  Name => To_Unbounded_String (B_Name), others => <>));

   procedure Build_Root is
   begin
      Root_Val := Dict_V;
      Root_Val.D.Include ("__parent__", Nil_V);
      Root_Val.D.Include ("+", New_Builtin ("+", Bi_Plus'Access));
      Root_Val.D.Include ("-", New_Builtin ("-", Bi_Minus'Access));
      Root_Val.D.Include ("*", New_Builtin ("*", Bi_Times'Access));
      Root_Val.D.Include ("/", New_Builtin ("/", Bi_Div'Access));
      Root_Val.D.Include ("%", New_Builtin ("%", Bi_Mod'Access));
      Root_Val.D.Include ("=", New_Builtin ("=", Bi_Eq'Access));
      Root_Val.D.Include ("!=", New_Builtin ("!=", Bi_Ne'Access));
      Root_Val.D.Include ("<", New_Builtin ("<", Bi_Lt'Access));
      Root_Val.D.Include (">", New_Builtin (">", Bi_Gt'Access));
      Root_Val.D.Include ("<=", New_Builtin ("<=", Bi_Le'Access));
      Root_Val.D.Include (">=", New_Builtin (">=", Bi_Ge'Access));
      Root_Val.D.Include ("not", New_Builtin ("not", Bi_Not'Access));
      Root_Val.D.Include ("list", New_Builtin ("list", Bi_List'Access));
      Root_Val.D.Include ("cons", New_Builtin ("cons", Bi_Cons'Access));
      Root_Val.D.Include ("head", New_Builtin ("head", Bi_Head'Access));
      Root_Val.D.Include ("tail", New_Builtin ("tail", Bi_Tail'Access));
      Root_Val.D.Include ("len", New_Builtin ("len", Bi_Len'Access));
      Root_Val.D.Include ("nth", New_Builtin ("nth", Bi_Nth'Access));
      Root_Val.D.Include ("push", New_Builtin ("push", Bi_Push'Access));
      Root_Val.D.Include ("set-nth", New_Builtin ("set-nth", Bi_Set_Nth'Access));
      Root_Val.D.Include ("slice", New_Builtin ("slice", Bi_Slice'Access));
      Root_Val.D.Include ("cat", New_Builtin ("cat", Bi_Cat'Access));
      Root_Val.D.Include ("str-len", New_Builtin ("str-len", Bi_Str_Len'Access));
      Root_Val.D.Include ("sub", New_Builtin ("sub", Bi_Sub'Access));
      Root_Val.D.Include ("split", New_Builtin ("split", Bi_Split'Access));
      Root_Val.D.Include ("find", New_Builtin ("find", Bi_Find'Access));
      Root_Val.D.Include ("upper", New_Builtin ("upper", Bi_Upper'Access));
      Root_Val.D.Include ("lower", New_Builtin ("lower", Bi_Lower'Access));
      Root_Val.D.Include ("trim", New_Builtin ("trim", Bi_Trim'Access));
      Root_Val.D.Include ("num->str", New_Builtin ("num->str", Bi_Num_Str'Access));
      Root_Val.D.Include ("str->num", New_Builtin ("str->num", Bi_Str_Num'Access));
      Root_Val.D.Include ("dict", New_Builtin ("dict", Bi_Dict'Access));
      Root_Val.D.Include ("get", New_Builtin ("get", Bi_Get'Access));
      Root_Val.D.Include ("put", New_Builtin ("put", Bi_Put'Access));
      Root_Val.D.Include ("has", New_Builtin ("has", Bi_Has'Access));
      Root_Val.D.Include ("keys", New_Builtin ("keys", Bi_Keys'Access));
      Root_Val.D.Include ("print", New_Builtin ("print", Bi_Print'Access));
      Root_Val.D.Include ("whisper", New_Builtin ("whisper", Bi_Whisper'Access));
      Root_Val.D.Include ("read-line", New_Builtin ("read-line", Bi_Read_Line'Access));
      Root_Val.D.Include ("slurp", New_Builtin ("slurp", Bi_Slurp'Access));
      Root_Val.D.Include ("spit", New_Builtin ("spit", Bi_Spit'Access));
      Root_Val.D.Include ("era", New_Builtin ("era", Bi_Era'Access));
      Root_Val.D.Include ("argv", New_Builtin ("argv", Bi_Argv'Access));
      Root_Val.D.Include ("entry-args", New_Builtin ("entry-args", Bi_Entry_Args'Access));
      Root_Val.D.Include ("root-env", New_Builtin ("root-env", Bi_Root_Env'Access));
      Root_Val.D.Include ("apply-fn", New_Builtin ("apply-fn", Bi_Apply_Fn'Access));
      Root_Val.D.Include ("type", New_Builtin ("type", Bi_Type'Access));
      Root_Val.D.Include ("is-tty", New_Builtin ("is-tty", Bi_Is_Tty'Access));
      Root_Val.D.Include ("error", New_Builtin ("error", Bi_Error'Access));
   end Build_Root;

   procedure Load_File (Path : String; Env : Value_Acc) is
      Forms : constant Value_Vectors.Vector := Parse_All (Slurp_File (Path));
      R     : Value_Acc;
   begin
      for I in 1 .. Natural (Forms.Length) loop
         R := Evaluate (Forms.Element (I), Env);
      end loop;
   end Load_File;

   function Dir_Of (P : String) return String is
   begin
      for I in reverse P'Range loop
         if P (I) = '/' then
            if I = P'First then
               return "/";
            end if;
            return P (P'First .. I - 1);
         end if;
      end loop;
      return ".";
   end Dir_Of;

   procedure Run_All is
      Self_Mode  : constant Boolean :=
        Argument_Count >= 1 and then Argument (1) = "--self";
   begin
      if Self_Mode then
         if Argument_Count < 2 then
            Raise_Arc ("usage: seed --self INTERP.arc ENTRY.arc [args...]");
         end if;
         for I in 4 .. Argument_Count loop
            Entry_Rest.Append (Str_V (Argument (I)));
         end loop;
         Build_Root;
         Load_File (Argument (2), Root_Val);
      else
         if Argument_Count < 1 then
            Raise_Arc ("usage: seed ENTRY.arc [args...] (or --self INTERP ENTRY)");
         end if;
         for I in 2 .. Argument_Count loop
            Entry_Rest.Append (Str_V (Argument (I)));
         end loop;
         Build_Root;
         declare
            Dir : constant String := Dir_Of (Command_Name);
            C1  : constant String := Dir & "/../archive/core.arc";
            C2  : constant String := "archive/core.arc";
         begin
            if Ada.Directories.Exists (C1) then
               Load_File (C1, Root_Val);
            elsif Ada.Directories.Exists (C2) then
               Load_File (C2, Root_Val);
            end if;
         end;
         Load_File (Argument (1), Root_Val);
      end if;
   end Run_All;

   Exit_Code : Integer := 0;

   task Runner is
      pragma Storage_Size (536870912);
      entry Done;
   end Runner;

   task body Runner is
   begin
      Run_All;
      accept Done;
   exception
      when E : Archive_Error =>
         Put_Line (Standard_Error,
           "! archive: " & Ada.Exceptions.Exception_Message (E));
         Exit_Code := 1;
         accept Done;
      when E : Storage_Error =>
         Put_Line (Standard_Error,
           "! archive: the strata collapsed (recursion too deep)");
         Exit_Code := 1;
         accept Done;
      when E : Others =>
         Put_Line (Standard_Error,
           "! archive: internal fault: "
             & Ada.Exceptions.Exception_Information (E));
         Exit_Code := 1;
         accept Done;
   end Runner;

begin
   Runner.Done;
   if Exit_Code < 0 or else Exit_Code > 255 then
      Exit_Code := 1;
   end if;
   Set_Exit_Status (Exit_Status'Val (Exit_Code));
end Seed;
