package body Psmem.Parse is

   procedure Kb_Field
     (Text   : String;
      Key    : String;
      Value  : out U64;
      Status : out Parse_Error)
   is
      function Is_Space (C : Character) return Boolean is
        (C = ' ' or else C = ASCII.HT or else C = ASCII.VT
         or else C = ASCII.FF or else C = ASCII.CR);

      Ten       : constant U64 := 10;
      P         : Integer := Text'First;
      Eol       : Integer;
      Line_Last : Integer;
      V         : Integer;
      D         : Integer;
      Acc       : U64;
      Digit     : U64;
   begin
      Value := 0;
      Status := PE_Missing;
      while P <= Text'Last loop
         Eol := P;
         while Eol <= Text'Last and then Text (Eol) /= ASCII.LF loop
            Eol := Eol + 1;
         end loop;
         Line_Last := Eol - 1;
         if Line_Last - P + 1 >= Key'Length
           and then Text (P .. P + Key'Length - 1) = Key
         then
            V := P + Key'Length;
            while V <= Line_Last and then Is_Space (Text (V)) loop
               V := V + 1;
            end loop;
            if V > Line_Last then
               Status := PE_No_Value;
               return;
            end if;
            Acc := 0;
            D := V;
            while D <= Line_Last and then Text (D) in '0' .. '9' loop
               Digit := U64 (Character'Pos (Text (D)) - Character'Pos ('0'));
               Acc := Acc * Ten + Digit;
               D := D + 1;
            end loop;
            if D = V then
               Status := PE_Bad_Value;
               return;
            end if;
            Value := Acc;
            Status := PE_OK;
            return;
         end if;
         P := Eol + 1;
      end loop;
   end Kb_Field;

   procedure Smaps_Rollup_Pss
     (Text : String; Value : out U64; Status : out Parse_Error) is
   begin
      Kb_Field (Text, "Pss:", Value, Status);
   end Smaps_Rollup_Pss;

   procedure Mem_Total
     (Text : String; Value : out U64; Status : out Parse_Error) is
   begin
      Kb_Field (Text, "MemTotal:", Value, Status);
   end Mem_Total;

   function Is_Pid_Name (S : String) return Boolean is
   begin
      if S'Length = 0 then
         return False;
      end if;
      for C of S loop
         if C not in '0' .. '9' then
            return False;
         end if;
      end loop;
      return True;
   end Is_Pid_Name;

   function Strip_Comm (S : String) return String is
   begin
      if S'Length > 0 and then S (S'Last) = ASCII.LF then
         return S (S'First .. S'Last - 1);
      end if;
      return S;
   end Strip_Comm;

   function Seq_Len (S : String; I : Integer) return Natural is
      C     : constant Natural := Character'Pos (S (I));
      Avail : constant Natural := S'Last - I + 1;
      Len   : Natural := 0;
      Cp    : Natural := 0;
      B     : Natural;
   begin
      if C < 16#80# then
         return 1;
      elsif C in 16#C0# .. 16#DF# then
         Len := 2;
         Cp := C mod 16#20#;
      elsif C in 16#E0# .. 16#EF# then
         Len := 3;
         Cp := C mod 16#10#;
      elsif C in 16#F0# .. 16#F7# then
         Len := 4;
         Cp := C mod 16#08#;
      else
         return 0;
      end if;
      if Avail < Len then
         return 0;
      end if;
      for K in 1 .. Len - 1 loop
         B := Character'Pos (S (I + K));
         if B / 16#40# /= 2 then
            return 0;
         end if;
         Cp := Cp * 16#40# + B mod 16#40#;
      end loop;
      if (Len = 2 and then Cp < 16#80#)
        or else (Len = 3 and then Cp < 16#800#)
        or else (Len = 4 and then Cp < 16#10000#)
        or else Cp > 16#10FFFF#
        or else (Cp >= 16#D800# and then Cp <= 16#DFFF#)
      then
         return 0;
      end if;
      return Len;
   end Seq_Len;

   function Lossy_Utf8 (S : String) return String is
      Buf : String (1 .. 3 * S'Length);
      Oi  : Natural := 0;
      I   : Integer := S'First;
      Len : Natural;
   begin
      while I <= S'Last loop
         Len := Seq_Len (S, I);
         if Len > 0 then
            Buf (Oi + 1 .. Oi + Len) := S (I .. I + Len - 1);
            Oi := Oi + Len;
            I := I + Len;
         else
            Buf (Oi + 1 .. Oi + 3) :=
              Character'Val (16#EF#) & Character'Val (16#BF#)
              & Character'Val (16#BD#);
            Oi := Oi + 3;
            I := I + 1;
         end if;
      end loop;
      return Buf (1 .. Oi);
   end Lossy_Utf8;

end Psmem.Parse;
