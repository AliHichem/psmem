with Ada.Unchecked_Conversion;
with Interfaces.C;         use Interfaces.C;
with Interfaces.C.Strings;
with System.Storage_Elements;

package body Psmem.Scan is

   use Ada.Strings.Unbounded;
   use type Psmem.Parse.U64;
   use type Psmem.Parse.Parse_Error;
   use type System.Address;

   protected body Pid_Source is
      procedure Next (Index : out Natural) is
      begin
         if Cur < Total then
            Cur := Cur + 1;
            Index := Cur;
         else
            Index := 0;
         end if;
      end Next;
   end Pid_Source;

   protected body Done_Count is
      procedure Expect (N : Natural) is
      begin
         Target := N;
      end Expect;

      procedure Finished is
      begin
         Count := Count + 1;
      end Finished;

      entry Wait_All when Count >= Target is
      begin
         null;
      end Wait_All;
   end Done_Count;

   task body Worker is
   begin
      Process_Pids (Ctx.all, Rep.all);
      Done.Finished;
   exception
      when others =>
         Done.Finished;
         raise;
   end Worker;

   --  libc, glibc x86-64.
   function C_Open (Path : System.Address; Flags : int) return int;
   pragma Import (C, C_Open, "open");

   function C_Read (Fd : int; Buf : System.Address; Count : size_t)
      return long;
   pragma Import (C, C_Read, "read");

   procedure C_Close (Fd : int);
   pragma Import (C, C_Close, "close");

   function Errno_Location return System.Address;
   pragma Import (C, Errno_Location, "__errno_location");

   function C_Opendir (Path : System.Address) return System.Address;
   pragma Import (C, C_Opendir, "opendir");

   function C_Readdir (Dir : System.Address) return System.Address;
   pragma Import (C, C_Readdir, "readdir");

   procedure C_Closedir (Dir : System.Address);
   pragma Import (C, C_Closedir, "closedir");

   function Sysconf (Name : int) return long;
   pragma Import (C, Sysconf, "sysconf");

   type Int_Access is access all int;
   function To_Int_Access is new Ada.Unchecked_Conversion
     (System.Address, Int_Access);
   function To_Chars_Ptr is new Ada.Unchecked_Conversion
     (System.Address, Interfaces.C.Strings.chars_ptr);

   O_Rdonly            : constant int := 0;
   Enoent              : constant int := 2;
   Sc_Nprocessors_Onln : constant int := 84;
   --  glibc x86-64 struct dirent: d_ino 8, d_off 8, d_reclen 2, d_type 1.
   Dirent_Name_Offset  : constant System.Storage_Elements.Storage_Offset :=
     19;

   Max_Proc_File : constant Natural := 65_536;
   Max_Meminfo   : constant Natural := 1_048_576;

   procedure Read_Capped
     (Path : String;
      Max  : Natural;
      Text : out Unbounded_String;
      Err  : out Read_Err)
   is
      P   : aliased constant char_array := To_C (Path);
      Fd  : constant int := C_Open (P'Address, O_Rdonly);
      Buf : aliased String (1 .. 4096);
      N   : long;
   begin
      Text := Null_Unbounded_String;
      if Fd < 0 then
         if To_Int_Access (Errno_Location).all = Enoent then
            Err := RD_Not_Found;
         else
            Err := RD_Other;
         end if;
         return;
      end if;
      Err := RD_OK;
      loop
         N := C_Read (Fd, Buf'Address, Buf'Length);
         exit when N = 0;
         if N < 0 then
            Err := RD_Other;
            exit;
         end if;
         Append (Text, Buf (1 .. Natural (N)));
         if Length (Text) > Max then
            Err := RD_Other;
            exit;
         end if;
      end loop;
      C_Close (Fd);
      if Err /= RD_OK then
         Text := Null_Unbounded_String;
      end if;
   end Read_Capped;

   --  Adds Procs and Pss to the entry named Name, creating it if new.
   procedure Add
     (Rep   : in out Report;
      Name  : Unbounded_String;
      Procs : Long_Integer;
      Pss   : Psmem.Parse.U64) is
   begin
      for I in Rep.Programs.First_Index .. Rep.Programs.Last_Index loop
         if Rep.Programs (I).Name = Name then
            Rep.Programs (I).Procs := Rep.Programs (I).Procs + Procs;
            Rep.Programs (I).Pss_Kb := Rep.Programs (I).Pss_Kb + Pss;
            return;
         end if;
      end loop;
      Rep.Programs.Append (Program'(Name, Procs, Pss));
   end Add;

   --  ENOENT is procfs reporting an exited process: not skipped.
   function Proc_Error (Err : Read_Err) return Proc_Kind is
     (if Err = RD_Not_Found then PK_No_Address_Space else PK_Unreadable);

   function Read_Process
     (Root : String;
      Pid  : String;
      Name : out Unbounded_String;
      Pss  : out Psmem.Parse.U64) return Proc_Kind
   is
      Rollup, Comm : Unbounded_String;
      Err          : Read_Err;
      Status       : Psmem.Parse.Parse_Error;
   begin
      Name := Null_Unbounded_String;
      Pss := 0;
      Read_Capped (Root & "/" & Pid & "/smaps_rollup", Max_Proc_File,
                   Rollup, Err);
      if Err /= RD_OK then
         return Proc_Error (Err);
      end if;
      Read_Capped (Root & "/" & Pid & "/comm", Max_Proc_File, Comm, Err);
      if Err /= RD_OK then
         return Proc_Error (Err);
      end if;
      Psmem.Parse.Smaps_Rollup_Pss (To_String (Rollup), Pss, Status);
      if Status = Psmem.Parse.PE_Missing then
         return PK_No_Address_Space;
      end if;
      if Status /= Psmem.Parse.PE_OK then
         return PK_Unreadable;
      end if;
      Name := To_Unbounded_String
        (Psmem.Parse.Lossy_Utf8
           (Psmem.Parse.Strip_Comm (To_String (Comm))));
      return PK_Counted;
   end Read_Process;

   --  Dynamic counter over the pid list: pids vary wildly in cost, so static
   --  chunks would leave workers idle.
   procedure Process_Pids (Ctx : in out Context; Rep : in out Report) is
      Index : Natural;
   begin
      loop
         Ctx.Src.Next (Index);
         exit when Index = 0;
         declare
            Name : Unbounded_String;
            Pss  : Psmem.Parse.U64;
            Kind : constant Proc_Kind :=
              Read_Process
                (To_String (Ctx.Root),
                 To_String (Pid_Vectors.Element (Ctx.Pids.all, Index)),
                 Name, Pss);
         begin
            case Kind is
               when PK_Unreadable =>
                  Rep.Skipped := Rep.Skipped + 1;
               when PK_Counted =>
                  Add (Rep, Name, 1, Pss);
               when PK_No_Address_Space =>
                  null;
            end case;
         end;
      end loop;
   end Process_Pids;

   function Less (L, R : Program) return Boolean is
   begin
      if L.Pss_Kb /= R.Pss_Kb then
         return L.Pss_Kb > R.Pss_Kb;
      end if;
      return L.Name < R.Name;
   end Less;

   package Program_Sort is new Program_Vectors.Generic_Sorting (Less);

   function Dirent_Name (Ent : System.Address) return String is
      Name_Ptr : constant Interfaces.C.Strings.chars_ptr :=
        To_Chars_Ptr (System.Storage_Elements."+"
                        (Ent, Dirent_Name_Offset));
   begin
      return Interfaces.C.Strings.Value (Name_Ptr);
   end Dirent_Name;

   function Scan (Root : String; Rep : out Report) return String is
      Mem    : Unbounded_String;
      Err    : Read_Err;
      Total  : Psmem.Parse.U64;
      Status : Psmem.Parse.Parse_Error;
      Pids   : constant Pid_List_Access := new Pid_Vectors.Vector;
   begin
      Rep := (Programs => Program_Vectors.Empty_Vector, others => <>);

      Read_Capped (Root & "/meminfo", Max_Meminfo, Mem, Err);
      if Err /= RD_OK then
         return "cannot read /proc/meminfo";
      end if;
      Psmem.Parse.Mem_Total (To_String (Mem), Total, Status);
      if Status /= Psmem.Parse.PE_OK then
         return "cannot parse MemTotal in /proc/meminfo";
      end if;
      Rep.Total_Kb := Total;

      declare
         Root_C : aliased constant char_array := To_C (Root);
         Dir    : constant System.Address := C_Opendir (Root_C'Address);
         Ent    : System.Address;
      begin
         if Dir = System.Null_Address then
            return "cannot read /proc";
         end if;
         loop
            Ent := C_Readdir (Dir);
            exit when Ent = System.Null_Address;
            declare
               Name : constant String := Dirent_Name (Ent);
            begin
               if Psmem.Parse.Is_Pid_Name (Name) then
                  Pids.Append (To_Unbounded_String (Name));
               end if;
            end;
         end loop;
         C_Closedir (Dir);
      end;

      declare
         Npids : constant Natural := Natural (Pids.Length);
      begin
         if Npids = 0 then
            return "";
         end if;

         declare
            Ncpu    : constant long := Sysconf (Sc_Nprocessors_Onln);
            Wanted  : constant Positive :=
              (if Ncpu > 0 then Positive (Ncpu) else 1);
            Nw      : constant Positive := Positive'Min (Wanted, Npids);
            Ctx     : constant Context_Access := new Context (Npids);
            Done    : constant Done_Access := new Done_Count;
            Reps    : constant Report_Array_Access :=
              new Report_Array (1 .. Nw);
            Workers : array (1 .. Nw) of Worker_Access := [others => null];
            Created : Natural := 0;
         begin
            Ctx.Root := To_Unbounded_String (Root);
            Ctx.Pids := Pids;

            for K in 1 .. Nw loop
               begin
                  Workers (K) :=
                    new Worker (Ctx, Done, Reps (K)'Access);
               exception
                  when Storage_Error | Tasking_Error =>
                     exit;
               end;
            end loop;

            for K in Workers'Range loop
               exit when Workers (K) = null;
               Created := K;
            end loop;

            if Created = 0 then
               Process_Pids (Ctx.all, Reps (1));
               Created := 1;
            else
               Done.Expect (Created);
               Done.Wait_All;
            end if;

            for K in 1 .. Created loop
               Rep.Skipped := Rep.Skipped + Reps (K).Skipped;
               for P of Reps (K).Programs loop
                  Add (Rep, P.Name, P.Procs, P.Pss_Kb);
               end loop;
            end loop;
         end;
      end;

      Program_Sort.Sort (Rep.Programs);
      for P of Rep.Programs loop
         Rep.Used_Kb := Rep.Used_Kb + P.Pss_Kb;
      end loop;
      return "";
   end Scan;

   function Lower (C : Character) return Character is
     (if C in 'A' .. 'Z' then Character'Val (Character'Pos (C) + 32)
      else C);

   --  ASCII case-insensitive substring test.
   function Contains_Ci (Name, Needle : String) return Boolean is
   begin
      if Needle'Length > Name'Length then
         return False;
      end if;
      for I in Name'First .. Name'Last - Needle'Length + 1 loop
         if (for all J in 0 .. Needle'Length - 1 =>
               Lower (Name (I + J)) = Lower (Needle (Needle'First + J)))
         then
            return True;
         end if;
      end loop;
      return False;
   end Contains_Ci;

   procedure Filter_Report (Rep : in out Report; Needle : String) is
      Kept : Program_Vectors.Vector;
      Used : Psmem.Parse.U64 := 0;
   begin
      if Needle'Length = 0 then
         return;
      end if;
      for P of Rep.Programs loop
         if Contains_Ci (To_String (P.Name), Needle) then
            Kept.Append (P);
            Used := Used + P.Pss_Kb;
         end if;
      end loop;
      Program_Vectors.Move (Target => Rep.Programs, Source => Kept);
      Rep.Used_Kb := Used;
   end Filter_Report;

end Psmem.Scan;
