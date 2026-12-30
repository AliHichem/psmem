with Ada.Command_Line;

package body Psmem.Args is

   use Ada.Strings.Unbounded;
   use Ada.Command_Line;

   Value_Buf_Max  : constant := 63;  --  C copies -n values into 64 bytes.
   Message_Max    : constant := 255; --  C message buffer is 256 bytes.

   procedure Fail
     (Text    : String;
      Action  : out Action_Kind;
      Message : out Unbounded_String) is
   begin
      Message := To_Unbounded_String (Text);
      Action := Bad_Argument;
   end Fail;

   function Parse_Base10 (S : String; N : out Long_Integer) return Boolean is
      I           : Natural := S'First;
      Neg         : Boolean := False;
      Digits_Seen : Boolean := False;
      Acc         : Long_Integer := 0;   --  Accumulated negatively.
      Overflow    : Boolean := False;

      function Is_Space (C : Character) return Boolean is
        (C = ' ' or else (C >= Character'Val (9)
                          and then C <= Character'Val (13)));
   begin
      N := 0;
      while I <= S'Last and then Is_Space (S (I)) loop
         I := I + 1;
      end loop;
      if I <= S'Last and then (S (I) = '+' or else S (I) = '-') then
         Neg := S (I) = '-';
         I := I + 1;
      end if;
      while I <= S'Last and then S (I) in '0' .. '9' loop
         Digits_Seen := True;
         declare
            D : constant Long_Integer :=
              Long_Integer (Character'Pos (S (I)) - Character'Pos ('0'));
         begin
            if Acc < (Long_Integer'First + D) / 10 then
               Overflow := True;
            else
               Acc := Acc * 10 - D;
            end if;
         end;
         I := I + 1;
      end loop;
      if not Digits_Seen or else I <= S'Last or else Overflow then
         return False;
      end if;
      if Neg then
         N := Acc;
         return True;
      end if;
      if Acc = Long_Integer'First then
         return False;
      end if;
      N := -Acc;
      return True;
   end Parse_Base10;

   function Flag_Value
     (Arg   : String;
      Index : in out Positive;
      Value : out Unbounded_String) return Boolean is
   begin
      if Arg'Length > 2 then
         Value := To_Unbounded_String (Arg (Arg'First + 2 .. Arg'Last));
         return True;
      end if;
      if Index + 1 > Argument_Count then
         return False;
      end if;
      Index := Index + 1;
      Value := To_Unbounded_String (Argument (Index));
      return True;
   end Flag_Value;

   function Clip (Text : String; Max : Natural) return String is
     (Text (Text'First .. Text'First + Natural'Min (Text'Length, Max) - 1));

   procedure Parse
     (Opts    : out Options;
      Action  : out Action_Kind;
      Message : out Unbounded_String)
   is
      I : Positive := 1;

   begin
      Opts := (others => <>);
      Opts.Top := 50;
      Action := Run;
      Message := Null_Unbounded_String;

      while I <= Argument_Count loop
         declare
            A : constant String := Argument (I);
         begin
            if A = "-h" or else A = "--help" then
               Action := Show_Help;
               return;
            elsif A = "--version" then
               Action := Show_Version;
               return;
            elsif A = "--json" then
               Opts.Json := True;
            elsif A'Length >= 2 and then A (A'First .. A'First + 1) = "-n" then
               declare
                  Raw : Unbounded_String;
                  N   : Long_Integer;
               begin
                  if not Flag_Value (A, I, Raw) then
                     Fail ("option -n requires a value", Action, Message);
                     return;
                  end if;
                  declare
                     V : constant String := To_String (Raw);
                  begin
                     if not Parse_Base10 (V, N) then
                        Fail ("invalid value for -n: '"
                              & Clip (V, Value_Buf_Max) & "'",
                              Action, Message);
                        return;
                     end if;
                  end;
                  Opts.Top := (if N <= 0 then 0 else N);
               end;
            elsif A'Length >= 2 and then A (A'First .. A'First + 1) = "-p" then
               declare
                  Raw : Unbounded_String;
               begin
                  if not Flag_Value (A, I, Raw) then
                     Fail ("option -p requires a value", Action, Message);
                     return;
                  end if;
                  Opts.Needle := Raw;
               end;
            else
               Fail
                 (Clip ("unexpected argument '" & A & "'", Message_Max),
                  Action, Message);
               return;
            end if;
         end;
         I := I + 1;
      end loop;
   end Parse;

end Psmem.Args;
