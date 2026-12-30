with Ada.Containers;
with Ada.Strings;
with Ada.Strings.Fixed;
with Ada.Strings.Unbounded;
with Psmem.Format;

package body Psmem.Render is

   use Ada.Strings.Unbounded;
   use type Psmem.Parse.U64;
   use type Ada.Containers.Count_Type;

   LF : constant Character := Character'Val (10);
   ESC : constant String := Character'Val (16#1B#) & "[";
   Reset : constant String := ESC & "0m";
   Middot : constant String :=
     Character'Val (16#C2#) & Character'Val (16#B7#);

   Name_Max  : constant := 32;
   Bar_Min   : constant := 10;
   Bar_Max   : constant := 60;

   function Img (V : Long_Integer) return String is
     (Ada.Strings.Fixed.Trim (Long_Integer'Image (V), Ada.Strings.Both));

   function Img (V : Psmem.Parse.U64) return String is
     (Ada.Strings.Fixed.Trim (Psmem.Parse.U64'Image (V), Ada.Strings.Both));

   function Img (V : Natural) return String is
     (Ada.Strings.Fixed.Trim (Natural'Image (V), Ada.Strings.Both));

   --  Share of the total used, as a percentage.
   function Share_Of
     (Rep : Psmem.Scan.Report; P : Psmem.Scan.Program) return Long_Float is
     (if Rep.Used_Kb = 0 then 0.0
      else Long_Float (P.Pss_Kb) * 100.0 / Long_Float (Rep.Used_Kb));

   function Top_Count
     (Rep : Psmem.Scan.Report; Top : Long_Integer) return Natural is
     (if Top <= 0 or else Top > Long_Integer (Rep.Programs.Length)
      then Natural (Rep.Programs.Length) else Natural (Top));

   function Json_String (Text : String) return String is
      B : Unbounded_String := To_Unbounded_String ("""");
   begin
      for C of Text loop
         case C is
            when '"' => Append (B, "\""");
            when '\' => Append (B, "\\");
            when Character'Val (10) => Append (B, "\n");
            when Character'Val (13) => Append (B, "\r");
            when Character'Val (9) => Append (B, "\t");
            when Character'Val (8) => Append (B, "\b");
            when Character'Val (12) => Append (B, "\f");
            when others =>
               if C < ' ' then
                  declare
                     Hex : constant String := "0123456789abcdef";
                     N   : constant Natural := Character'Pos (C);
                  begin
                     Append (B, "\u00");
                     Append (B, Hex (Hex'First + N / 16));
                     Append (B, Hex (Hex'First + N mod 16));
                  end;
               else
                  Append (B, C);
               end if;
         end case;
      end loop;
      Append (B, '"');
      return To_String (B);
   end Json_String;

   function Json (Rep : Psmem.Scan.Report; Top : Long_Integer) return String
   is
      Shown : constant Natural := Top_Count (Rep, Top);
      B     : Unbounded_String;
   begin
      Append (B, "{" & LF & "  ""total_kb"": " & Img (Rep.Total_Kb)
              & "," & LF & "  ""used_kb"": " & Img (Rep.Used_Kb)
              & "," & LF & "  ""program_count"": "
              & Img (Natural (Rep.Programs.Length))
              & "," & LF & "  ""skipped"": " & Img (Rep.Skipped)
              & "," & LF & "  ""programs"": ");
      if Shown = 0 then
         Append (B, "[]" & LF & "}" & LF);
         return To_String (B);
      end if;
      Append (B, "[" & LF);
      for I in 1 .. Shown loop
         declare
            P : Psmem.Scan.Program renames Rep.Programs (I);
         begin
            Append (B, "    {" & LF & "      ""name"": "
                    & Json_String (To_String (P.Name))
                    & "," & LF & "      ""procs"": " & Img (P.Procs)
                    & "," & LF & "      ""pss_kb"": " & Img (P.Pss_Kb)
                    & "," & LF & "      ""share_percent"": "
                    & Psmem.Format.Share_Text (Share_Of (Rep, P))
                    & LF & "    }");
            if I < Shown then
               Append (B, ",");
            end if;
            Append (B, LF);
         end;
      end loop;
      Append (B, "  ]" & LF & "}" & LF);
      return To_String (B);
   end Json;

   function Pad_Right (Text : String; W : Natural) return String is
      N : constant Natural := Psmem.Format.Cp_Count (Text);
   begin
      return (if N < W then [1 .. W - N => ' '] else "") & Text;
   end Pad_Right;

   function Pad_Left (Text : String; W : Natural) return String is
      N : constant Natural := Psmem.Format.Cp_Count (Text);
   begin
      return Text & (if N < W then [1 .. W - N => ' '] else "");
   end Pad_Left;

   function Level_Color (Share : Long_Float) return String is
     (if Share < 10.0 then ESC & "32m"
      elsif Share <= 25.0 then ESC & "33m"
      else ESC & "31m");

   function Table
     (Rep    : Psmem.Scan.Report;
      Top    : Long_Integer;
      Width  : Long_Integer;
      Pretty : Boolean) return String
   is
      Rows    : constant Natural := Top_Count (Rep, Top);
      Name_W  : Natural := 7;   --  "PROGRAM"
      Procs_W : Natural := 5;   --  "PROCS"
      Mem_W   : Natural := 6;   --  "MEMORY"
      Max_Pss : Psmem.Parse.U64 := 1;
      Pct_W   : constant Natural := (if Rows = 0 then 4 else 6);
      Bar_W   : Long_Integer;
      B       : Unbounded_String;
   begin
      for I in 1 .. Rows loop
         declare
            P : Psmem.Scan.Program renames Rep.Programs (I);
         begin
            Name_W := Natural'Max
              (Name_W,
               Natural'Min (Psmem.Format.Cp_Count (To_String (P.Name)),
                            Name_Max));
            Procs_W := Natural'Max (Procs_W, Img (P.Procs)'Length);
            Mem_W := Natural'Max
              (Mem_W, Psmem.Format.Format_Kb (P.Pss_Kb)'Length);
            if P.Pss_Kb > Max_Pss then
               Max_Pss := P.Pss_Kb;
            end if;
         end;
      end loop;

      Bar_W :=
        (if Rows = 0 then 5
         else Long_Integer'Max
                (Bar_Min,
                 Long_Integer'Min
                   (Bar_Max,
                    Width - Long_Integer
                      (Name_W + Procs_W + Mem_W + 6 + Pct_W + 4))));

      Append (B, Img (Natural (Rep.Programs.Length)) & " program"
              & (if Rep.Programs.Length = 1 then "" else "s")
              & " " & Middot & " "
              & Psmem.Format.Format_Kb (Rep.Used_Kb) & " used "
              & Middot & " " & Psmem.Format.Format_Kb (Rep.Total_Kb)
              & " total" & LF);

      Append (B, " " & Pad_Left ("PROGRAM", Name_W)
              & "  " & Pad_Right ("PROCS", Procs_W)
              & "  " & Pad_Right ("MEMORY", Mem_W)
              & "  " & Pad_Left ("SHARE", Natural (Bar_W))
              & "  " & Pad_Right ("USE%", Pct_W) & " " & LF);

      for I in reverse 1 .. Rows loop
         declare
            P      : Psmem.Scan.Program renames Rep.Programs (I);
            Share  : constant Long_Float := Share_Of (Rep, P);
            Filled : Long_Integer := 0;
            Color  : constant String :=
              (if Pretty then Level_Color (Share) else "");
            Reset_S : constant String := (if Pretty then Reset else "");
         begin
            if Max_Pss /= 0 and then Bar_W /= 0 then
               Filled := Long_Integer
                 (Long_Float'Rounding
                    (Long_Float (P.Pss_Kb) / Long_Float (Max_Pss)
                     * Long_Float (Bar_W)));
               if P.Pss_Kb > 0 and then Filled < 1 then
                  Filled := 1;
               end if;
            end if;
            Append (B, " " & Pad_Left
                      (Psmem.Format.Cp_Truncate
                         (To_String (P.Name), Name_W), Name_W)
                    & "  " & Pad_Right (Img (P.Procs), Procs_W)
                    & "  " & Pad_Right
                      (Psmem.Format.Format_Kb (P.Pss_Kb), Mem_W)
                    & "  " & Color
                    & [1 .. Natural (Filled) => '#']
                    & [1 .. Natural (Bar_W - Filled) => ' ']
                    & Reset_S & "  " & Color
                    & Pad_Right (Psmem.Format.Percent_Text (Share), Pct_W)
                    & Reset_S & " " & LF);
         end;
      end loop;
      return To_String (B);
   end Table;

end Psmem.Render;
