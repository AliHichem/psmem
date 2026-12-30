--  Pure procfs text parsers, port of implementations/c/src/parse.c.
package Psmem.Parse is

   type Parse_Error is (PE_OK, PE_Missing, PE_No_Value, PE_Bad_Value);

   --  Wraps at 2**64 like the C uint64_t it mirrors.
   type U64 is mod 2 ** 64;

   --  First integer after the first line starting with Key (e.g. "Pss:").
   procedure Kb_Field
     (Text   : String;
      Key    : String;
      Value  : out U64;
      Status : out Parse_Error);

   procedure Smaps_Rollup_Pss
     (Text : String; Value : out U64; Status : out Parse_Error);

   procedure Mem_Total
     (Text : String; Value : out U64; Status : out Parse_Error);

   --  Non-empty and all ASCII digits.
   function Is_Pid_Name (S : String) return Boolean;

   --  S without one trailing LF.
   function Strip_Comm (S : String) return String;

   --  Invalid UTF-8 bytes replaced by U+FFFD, one per bad byte.
   function Lossy_Utf8 (S : String) return String;

private

   --  Length of the valid UTF-8 sequence starting at S (I), or 0.
   function Seq_Len (S : String; I : Integer) return Natural;

end Psmem.Parse;
