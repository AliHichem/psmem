with Ada.Strings.Unbounded;

--  Port of parse_args and usage_text in implementations/c/src/main.c.
package Psmem.Args is

   Version : constant String := "0.1.0";

   Usage_Text : constant String :=
     "usage: psmem_ada [-n N] [-p NAME] [--json]" & Character'Val (10)
     & Character'Val (10)
     & "  -n N        show the top N programs (default 50, 0 = all)"
     & Character'Val (10)
     & "  -p NAME     only programs whose name contains NAME "
     & "(case-insensitive)" & Character'Val (10)
     & "  --json      print JSON instead of a table" & Character'Val (10)
     & "  --version   print the version and exit" & Character'Val (10)
     & "  -h, --help  print this help and exit" & Character'Val (10);

   type Action_Kind is (Run, Show_Help, Show_Version, Bad_Argument);

   type Options is record
      Top    : Long_Integer := 50;
      Needle : Ada.Strings.Unbounded.Unbounded_String;
      Json   : Boolean := False;
   end record;

   --  Parses Ada.Command_Line. On Bad_Argument, Message holds the text for
   --  "psmem_ada: <Message>".
   procedure Parse
     (Opts    : out Options;
      Action  : out Action_Kind;
      Message : out Ada.Strings.Unbounded.Unbounded_String);

private

   procedure Fail
     (Text    : String;
      Action  : out Action_Kind;
      Message : out Ada.Strings.Unbounded.Unbounded_String);

   function Parse_Base10 (S : String; N : out Long_Integer) return Boolean;

   --  Attached text after a two-letter flag, else the next argument.
   function Flag_Value
     (Arg   : String;
      Index : in out Positive;
      Value : out Ada.Strings.Unbounded.Unbounded_String) return Boolean;

   function Clip (Text : String; Max : Natural) return String;

end Psmem.Args;
