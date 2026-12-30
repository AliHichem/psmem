with Psmem.Parse;

--  Port of implementations/c/src/format.c.
package Psmem.Format is

   --  "512 KiB" below 1 MiB, "1.5 MiB" below 1 GiB, "3.00 GiB" otherwise.
   function Format_Kb (Kb : Psmem.Parse.U64) return String;

   --  Shortest decimal that reads back as the same double (serde style).
   function Share_Text (V : Long_Float) return String;

   --  "%.1f%%" as the table prints shares.
   function Percent_Text (V : Long_Float) return String;

   --  Counts UTF-8 code points (input already valid UTF-8).
   function Cp_Count (S : String) return Natural;

   --  Byte length of the first N code points of S.
   function Cp_Prefix_Bytes (S : String; N : Natural) return Natural;

   --  S, or its first Width-1 code points followed by U+2026 when longer.
   function Cp_Truncate (S : String; Width : Positive) return String;

private

   --  Rewrites an "%.*e" result as format.c does.
   function Post_Exp (S : String) return String;

end Psmem.Format;
