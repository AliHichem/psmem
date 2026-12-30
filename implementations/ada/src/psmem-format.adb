with Ada.Strings;
with Ada.Strings.Fixed;
with Interfaces.C; use Interfaces.C;
with System;

package body Psmem.Format is

   use type Psmem.Parse.U64;

   --  Variadic libc snprintf is only used with integer arguments: the
   --  x86-64 SysV variadic ABI needs %al set for vector arguments, which
   --  a non-variadic Ada call does not do, so doubles go through strfromd.
   procedure Snprintf_Ull
     (Buf : System.Address; N : size_t; Fmt : System.Address;
      V   : unsigned_long_long);
   pragma Import (C, Snprintf_Ull, "snprintf");

   procedure Snprintf_Ll
     (Buf : System.Address; N : size_t; Fmt : System.Address;
      V   : long_long);
   pragma Import (C, Snprintf_Ll, "snprintf");

   --  C99 non-variadic double formatter; the result is ignored here.
   procedure Strfromd
     (Buf : System.Address; N : size_t; Fmt : System.Address;
      V   : double);
   pragma Import (C, Strfromd, "strfromd");

   function Strtod (S : System.Address; E : System.Address) return double;
   pragma Import (C, Strtod, "strtod");

   Buf_Size : constant size_t := 128;
   subtype Buffer is char_array (0 .. Buf_Size - 1);

   function Text (B : Buffer) return String is
     (To_Ada (B, Trim_Nul => True));

   function Img (N : Natural) return String;

   function Dbl (Fmt : String; V : double) return String;

   function Strtod_Equals (S : String; V : double) return Boolean;

   function Img (N : Natural) return String is
     (Ada.Strings.Fixed.Trim (Natural'Image (N), Ada.Strings.Left));

   --  Format V with a strfromd conversion such as "%.1f" or "%.5e".
   function Dbl (Fmt : String; V : double) return String is
      B : aliased Buffer := [others => nul];
      F : aliased constant char_array := To_C (Fmt);
   begin
      Strfromd (B'Address, Buf_Size, F'Address, V);
      return Text (B);
   end Dbl;

   function Strtod_Equals (S : String; V : double) return Boolean is
      C : aliased constant char_array := To_C (S);
   begin
      return Strtod (C'Address, System.Null_Address) = V;
   end Strtod_Equals;

   function Post_Exp (S : String) return String is
      E : Natural := S'First;
   begin
      while E <= S'Last and then S (E) /= 'e' loop
         E := E + 1;
      end loop;
      if E > S'Last then
         return S;
      end if;
      declare
         Mant_End : constant Natural :=
           (if E - S'First >= 2 and then S (E - 2) = '.'
              and then S (E - 1) = '0'
            then E - 3 else E - 1);
         Head     : constant String := S (S'First .. Mant_End);
         Rest     : constant String := S (E + 1 .. S'Last);
         Has_Sign : constant Boolean :=
           Rest'Length > 0 and then (Rest (Rest'First) = '-'
                                     or else Rest (Rest'First) = '+');
         Sign     : constant String :=
           (if Has_Sign then Rest (Rest'First .. Rest'First) else "");
         Num      : constant String :=
           Rest (Rest'First + Sign'Length .. Rest'Last);
         D        : Natural := Num'First;
      begin
         while D < Num'Last and then Num (D) = '0' loop
            D := D + 1;
         end loop;
         return Head & "e" & Sign & Num (D .. Num'Last);
      end;
   end Post_Exp;

   function Format_Kb (Kb : Psmem.Parse.U64) return String is
      B   : aliased Buffer := [others => nul];
      Mib : double;
   begin
      if Kb < 1024 then
         declare
            F : aliased constant char_array := To_C ("%llu KiB");
         begin
            Snprintf_Ull (B'Address, Buf_Size, F'Address,
                          unsigned_long_long (Kb));
         end;
         return Text (B);
      end if;
      Mib := double (Kb) / 1024.0;
      if Mib < 1024.0 then
         return Dbl ("%.1f", Mib) & " MiB";
      end if;
      return Dbl ("%.2f", Mib / 1024.0) & " GiB";
   end Format_Kb;

   function Share_Text (V : Long_Float) return String is
      B  : aliased Buffer := [others => nul];
      Dv : constant double := double (V);
   begin
      if V = 0.0 then
         return "0";
      end if;
      if V = Long_Float'Floor (V) and then abs V < 1.0e15 then
         declare
            F : aliased constant char_array := To_C ("%lld");
         begin
            Snprintf_Ll (B'Address, Buf_Size, F'Address, long_long (V));
         end;
         return Text (B);
      end if;
      if V < 1.0e-6 then
         for P in 1 .. 17 loop
            declare
               S : constant String := Dbl ("%." & Img (P) & "e", Dv);
            begin
               if Strtod_Equals (S, Dv) then
                  return Post_Exp (S);
               end if;
            end;
         end loop;
         return Dbl ("%.17e", Dv);
      end if;
      for P in 1 .. 20 loop
         declare
            S : constant String := Dbl ("%." & Img (P) & "f", Dv);
         begin
            if Strtod_Equals (S, Dv) then
               return S;
            end if;
         end;
      end loop;
      return Dbl ("%.17f", Dv);
   end Share_Text;

   function Percent_Text (V : Long_Float) return String is
     (Dbl ("%.1f", double (V)) & "%");

   function Is_Cont (C : Character) return Boolean is
     (Character'Pos (C) / 16#40# = 2);

   function Cp_Count (S : String) return Natural is
      N : Natural := 0;
   begin
      for C of S loop
         if not Is_Cont (C) then
            N := N + 1;
         end if;
      end loop;
      return N;
   end Cp_Count;

   function Cp_Prefix_Bytes (S : String; N : Natural) return Natural is
      I     : Natural := 0;
      Count : Natural := 0;
   begin
      while I < S'Length and then Count < N loop
         I := I + 1;
         while I < S'Length and then Is_Cont (S (S'First + I)) loop
            I := I + 1;
         end loop;
         Count := Count + 1;
      end loop;
      return I;
   end Cp_Prefix_Bytes;

   function Cp_Truncate (S : String; Width : Positive) return String is
   begin
      if Cp_Count (S) <= Width then
         return S;
      end if;
      declare
         Bytes : constant Natural := Cp_Prefix_Bytes (S, Width - 1);
      begin
         return S (S'First .. S'First + Bytes - 1)
           & Character'Val (16#E2#) & Character'Val (16#80#)
           & Character'Val (16#A6#);
      end;
   end Cp_Truncate;

end Psmem.Format;
