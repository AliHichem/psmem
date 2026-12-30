--  Unit tests for Psmem.Parse and Psmem.Format, mirroring
--  implementations/c/tests/test_parse.c.

with Ada.Command_Line;
with Ada.Text_IO;
with Psmem.Format;
with Psmem.Parse;

procedure Test_Parse is

   use Psmem.Parse;

   LF : constant Character := Character'Val (10);

   function Byte (N : Natural) return Character is (Character'Val (N));

   Failures : Natural := 0;

   procedure Check (Cond : Boolean; Label : String);

   procedure Check_Kb
     (Text   : String;
      Key    : String;
      Want   : Parse_Error;
      Value  : U64 := 0;
      Label  : String);

   procedure Check_Str (Got, Want, Label : String);

   procedure Check (Cond : Boolean; Label : String) is
   begin
      if not Cond then
         Ada.Text_IO.Put_Line ("FAIL test_parse.adb: " & Label);
         Failures := Failures + 1;
      end if;
   end Check;

   --  Expected status, and the value when the status is PE_OK.
   procedure Check_Kb
     (Text   : String;
      Key    : String;
      Want   : Parse_Error;
      Value  : U64 := 0;
      Label  : String)
   is
      Got  : U64;
      Stat : Parse_Error;
   begin
      Kb_Field (Text, Key, Got, Stat);
      Check (Stat = Want and then (Want /= PE_OK or else Got = Value), Label);
   end Check_Kb;

   procedure Check_Str (Got, Want, Label : String) is
   begin
      Check (Got = Want, Label);
   end Check_Str;

   Val  : U64;
   Stat : Parse_Error;

begin
   --  kb_field
   Check_Kb ("Pss: 1234 kB" & LF, "Pss:", PE_OK, 1234, "kb_field basic");
   Check_Kb ("Rss: 1 kB" & LF & "Pss: 42 kB" & LF, "Pss:", PE_OK, 42,
             "kb_field second line");
   Check_Kb ("Rss: 1 kB" & LF, "Pss:", PE_Missing,
             Label => "kb_field missing");
   Check_Kb ("Pss:" & LF, "Pss:", PE_No_Value, Label => "kb_field no value");
   Check_Kb ("Pss:  " & LF, "Pss:", PE_No_Value,
             Label => "kb_field blank value");
   Check_Kb ("Pss: abc kB" & LF, "Pss:", PE_Bad_Value,
             Label => "kb_field bad value");
   Check_Kb ("Pss: -5 kB" & LF, "Pss:", PE_Bad_Value,
             Label => "kb_field negative");
   Check_Kb ("xxPss: 9 kB" & LF, "Pss:", PE_Missing,
             Label => "kb_field key must start a line");
   Check_Kb ("MemTotal: 16384000 kB" & LF, "MemTotal:", PE_OK, 16384000,
             "kb_field MemTotal");

   Smaps_Rollup_Pss ("Pss: 7 kB", Val, Stat);
   Check (Stat = PE_OK and then Val = 7, "smaps_rollup_pss");

   --  is_pid_name
   Check (Is_Pid_Name ("1234"), "is_pid_name digits");
   Check (not Is_Pid_Name (""), "is_pid_name empty");
   Check (not Is_Pid_Name ("12a"), "is_pid_name mixed");
   Check (not Is_Pid_Name ("self"), "is_pid_name self");

   --  strip_comm
   Check_Str (Strip_Comm ("my prog" & LF), "my prog",
              "strip_comm trailing LF");
   Check_Str (Strip_Comm ("nonl"), "nonl", "strip_comm no LF");

   --  lossy_utf8
   Check_Str (Lossy_Utf8 ("plain"), "plain", "lossy_utf8 plain");
   Check_Str (Lossy_Utf8 (Byte (16#63#) & "af" & Byte (16#C3#)
                          & Byte (16#A9#)),
              "caf" & Byte (16#C3#) & Byte (16#A9#), "lossy_utf8 valid");
   Check_Str (Lossy_Utf8 ("a" & Byte (16#FF#) & "b"),
              "a" & Byte (16#EF#) & Byte (16#BF#) & Byte (16#BD#) & "b",
              "lossy_utf8 invalid byte");
   Check_Str (Lossy_Utf8 (Byte (16#C0#) & Byte (16#80#)),
              (Byte (16#EF#) & Byte (16#BF#) & Byte (16#BD#))
              & (Byte (16#EF#) & Byte (16#BF#) & Byte (16#BD#)),
              "lossy_utf8 overlong NUL");

   --  format_kb
   Check_Str (Psmem.Format.Format_Kb (512), "512 KiB", "format_kb KiB");
   Check_Str (Psmem.Format.Format_Kb (1536), "1.5 MiB", "format_kb MiB");
   Check_Str (Psmem.Format.Format_Kb (3 * 1024 * 1024), "3.00 GiB",
              "format_kb GiB");

   --  share_text
   Check_Str (Psmem.Format.Share_Text (0.0), "0", "share_text zero");
   Check_Str (Psmem.Format.Share_Text (100.0), "100", "share_text hundred");
   Check_Str (Psmem.Format.Share_Text (12.5), "12.5", "share_text fraction");
   Check_Str (Psmem.Format.Share_Text (1.0E-7), "1e-7",
              "share_text exponent");

   --  cp_count / cp_truncate
   Check (Psmem.Format.Cp_Count ("abc") = 3, "cp_count ascii");
   Check (Psmem.Format.Cp_Count (Byte (16#E2#) & Byte (16#80#)
                                 & Byte (16#A6#)) = 1, "cp_count ellipsis");
   Check_Str (Psmem.Format.Cp_Truncate ("abcdefghij", 4),
              "abc" & Byte (16#E2#) & Byte (16#80#) & Byte (16#A6#),
              "cp_truncate long");
   Check_Str (Psmem.Format.Cp_Truncate ("abc", 4), "abc", "cp_truncate short");

   if Failures > 0 then
      Ada.Text_IO.Put_Line (Natural'Image (Failures) (2 .. Natural'Image
        (Failures)'Last) & " failure(s)");
      Ada.Command_Line.Set_Exit_Status (1);
   else
      Ada.Text_IO.Put_Line ("all tests passed");
   end if;
end Test_Parse;
