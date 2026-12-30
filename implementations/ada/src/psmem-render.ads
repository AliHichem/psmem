with Psmem.Parse;
with Psmem.Scan;

--  Port of render_json and render_table in implementations/c/src/main.c.
package Psmem.Render is

   --  Top <= 0 shows every program.
   function Json (Rep : Psmem.Scan.Report; Top : Long_Integer) return String;

   --  Width is the terminal width in columns. Pretty adds ANSI colour.
   function Table
     (Rep    : Psmem.Scan.Report;
      Top    : Long_Integer;
      Width  : Long_Integer;
      Pretty : Boolean) return String;

private

   function Img (V : Long_Integer) return String;
   function Img (V : Psmem.Parse.U64) return String;
   function Img (V : Natural) return String;

   function Share_Of
     (Rep : Psmem.Scan.Report; P : Psmem.Scan.Program) return Long_Float;

   function Top_Count
     (Rep : Psmem.Scan.Report; Top : Long_Integer) return Natural;

   function Json_String (Text : String) return String;

   function Pad_Right (Text : String; W : Natural) return String;
   function Pad_Left (Text : String; W : Natural) return String;

   function Level_Color (Share : Long_Float) return String;

end Psmem.Render;
