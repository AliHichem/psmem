with Ada.Containers.Vectors;
with Ada.Strings.Unbounded;
with System;
with Psmem.Parse;

--  /proc scan, port of the scan/filter half of implementations/c/src/main.c.
package Psmem.Scan is

   use type Ada.Strings.Unbounded.Unbounded_String;

   type Program is record
      Name   : Ada.Strings.Unbounded.Unbounded_String;
      Procs  : Long_Integer;
      Pss_Kb : Psmem.Parse.U64;
   end record;

   package Program_Vectors is new Ada.Containers.Vectors (Positive, Program);

   type Report is record
      Programs : Program_Vectors.Vector;
      Used_Kb  : Psmem.Parse.U64 := 0;
      Total_Kb : Psmem.Parse.U64 := 0;
      Skipped  : Natural := 0;
   end record;

   --  Fills Rep from Root (normally "/proc") and sorts it by PSS descending,
   --  then name ascending. Returns "" on success, else the C error message.
   function Scan (Root : String; Rep : out Report) return String;

   --  Keeps programs whose name contains Needle (ASCII case-insensitive) and
   --  recomputes Used_Kb. An empty Needle keeps everything.
   procedure Filter_Report (Rep : in out Report; Needle : String);

private

   package Pid_Vectors is new Ada.Containers.Vectors
     (Positive, Ada.Strings.Unbounded.Unbounded_String);
   type Pid_List_Access is access all Pid_Vectors.Vector;

   type Read_Err is (RD_OK, RD_Not_Found, RD_Other);
   type Proc_Kind is (PK_Counted, PK_No_Address_Space, PK_Unreadable);

   type Report_Array is array (Positive range <>) of aliased Report;
   type Report_Array_Access is access all Report_Array;

   --  Hands out pid indices 1 .. Total to competing workers; 0 means done.
   protected type Pid_Source (Total : Natural) is
      procedure Next (Index : out Natural);
   private
      Cur : Natural := 0;
   end Pid_Source;

   type Context (Total : Natural) is limited record
      Root : Ada.Strings.Unbounded.Unbounded_String;
      Pids : Pid_List_Access;
      Src  : Pid_Source (Total);
   end record;
   type Context_Access is access all Context;

   protected type Done_Count is
      procedure Expect (N : Natural);
      procedure Finished;
      entry Wait_All;
   private
      Target : Natural := 0;
      Count  : Natural := 0;
   end Done_Count;
   type Done_Access is access all Done_Count;

   type Report_Access is access all Report;

   task type Worker (Ctx  : Context_Access;
                     Done : Done_Access;
                     Rep  : Report_Access);
   type Worker_Access is access Worker;

   procedure Read_Capped
     (Path : String;
      Max  : Natural;
      Text : out Ada.Strings.Unbounded.Unbounded_String;
      Err  : out Read_Err);

   procedure Add
     (Rep   : in out Report;
      Name  : Ada.Strings.Unbounded.Unbounded_String;
      Procs : Long_Integer;
      Pss   : Psmem.Parse.U64);

   procedure Process_Pids (Ctx : in out Context; Rep : in out Report);

   function Proc_Error (Err : Read_Err) return Proc_Kind;

   function Read_Process
     (Root : String;
      Pid  : String;
      Name : out Ada.Strings.Unbounded.Unbounded_String;
      Pss  : out Psmem.Parse.U64) return Proc_Kind;

   function Less (L, R : Program) return Boolean;

   function Dirent_Name (Ent : System.Address) return String;

   function Lower (C : Character) return Character;

   function Contains_Ci (Name, Needle : String) return Boolean;

end Psmem.Scan;
