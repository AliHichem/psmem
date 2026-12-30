--  psmem_ada: PSS memory per program, read from /proc. Read-only.
--  Port of implementations/c/src/main.c (main, terminal helpers).

with Ada.Command_Line;
with Ada.IO_Exceptions;
with Ada.Strings.Fixed;
with Ada.Strings.Unbounded;
with Ada.Text_IO;
with Ada.Unchecked_Conversion;
with Interfaces.C;
with Interfaces.C.Strings;
with System;
with System.Storage_Elements;
with Psmem.Args;
with Psmem.Render;
with Psmem.Scan;

procedure Main is

   use Ada.Strings.Unbounded;
   use type Interfaces.C.int;
   use type Interfaces.C.unsigned_short;
   use type Interfaces.C.unsigned;
   use type Interfaces.C.Strings.chars_ptr;

   Sigpipe     : constant Interfaces.C.int := 13;
   Sig_Ign     : constant System.Address :=
     System.Storage_Elements.To_Address (1);
   Stdout_Fd   : constant Interfaces.C.int := 1;
   Tiocgwinsz  : constant Interfaces.C.unsigned_long := 16#5413#;
   Epipe       : constant Interfaces.C.int := 32;
   Fallback_Width : constant Long_Integer := 80;

   LF : constant Character := Character'Val (10);

   --  struct winsize (glibc x86-64): four unsigned shorts.
   type Winsize is record
      Row    : Interfaces.C.unsigned_short := 0;
      Col    : Interfaces.C.unsigned_short := 0;
      Xpixel : Interfaces.C.unsigned_short := 0;
      Ypixel : Interfaces.C.unsigned_short := 0;
   end record
     with Convention => C;

   function C_Signal
     (Sig : Interfaces.C.int; Handler : System.Address) return System.Address;
   pragma Import (C, C_Signal, "signal");

   function C_Isatty (Fd : Interfaces.C.int) return Interfaces.C.int;
   pragma Import (C, C_Isatty, "isatty");

   function C_Ioctl
     (Fd : Interfaces.C.int; Req : Interfaces.C.unsigned_long;
      Arg : System.Address) return Interfaces.C.int;
   pragma Import (C, C_Ioctl, "ioctl");

   function C_Geteuid return Interfaces.C.unsigned;
   pragma Import (C, C_Geteuid, "geteuid");

   function C_Getenv (Name : Interfaces.C.char_array)
     return Interfaces.C.Strings.chars_ptr;
   pragma Import (C, C_Getenv, "getenv");

   function C_Strerror (Err : Interfaces.C.int)
     return Interfaces.C.Strings.chars_ptr;
   pragma Import (C, C_Strerror, "strerror");

   function Errno_Location return System.Address;
   pragma Import (C, Errno_Location, "__errno_location");

   type Int_Access is access all Interfaces.C.int;

   function To_Int_Access is new Ada.Unchecked_Conversion
     (System.Address, Int_Access);

   function Errno return Interfaces.C.int;

   function Strerror (Err : Interfaces.C.int) return String;

   function Stdout_Width return Long_Integer;

   function No_Color_Set return Boolean;

   procedure Emit (Text : String);

   function Errno return Interfaces.C.int is
     (To_Int_Access (Errno_Location).all);

   function Strerror (Err : Interfaces.C.int) return String is
     (Interfaces.C.Strings.Value (C_Strerror (Err)));

   --  Width of stdout in columns, or 0 when unknown.
   function Stdout_Width return Long_Integer is
      Ws : aliased Winsize;
   begin
      if C_Ioctl (Stdout_Fd, Tiocgwinsz, Ws'Address) /= 0 or else Ws.Col = 0
      then
         return 0;
      end if;
      return Long_Integer (Ws.Col);
   end Stdout_Width;

   function No_Color_Set return Boolean is
      P : constant Interfaces.C.Strings.chars_ptr :=
        C_Getenv (Interfaces.C.To_C ("NO_COLOR"));
   begin
      if P = Interfaces.C.Strings.Null_Ptr then
         return False;
      end if;
      declare
         V : constant String := Interfaces.C.Strings.Value (P);
      begin
         return V'Length > 0;
      end;
   end No_Color_Set;

   Rc : Natural := 0;

   --  Writes Text to stdout once, as the C fwrite/fflush pair does. EPIPE is
   --  silent; any other failure is reported on stderr with exit status 1.
   procedure Emit (Text : String) is
      Start : Natural := Text'First;
   begin
      --  Put_Line per line: Put does not reset Text_IO's column on LF, and
      --  the runtime would then add a spurious newline at exit.
      for I in Text'Range loop
         if Text (I) = LF then
            Ada.Text_IO.Put_Line (Text (Start .. I - 1));
            Start := I + 1;
         end if;
      end loop;
      if Start <= Text'Last then
         Ada.Text_IO.Put (Text (Start .. Text'Last));
      end if;
      Ada.Text_IO.Flush;
   exception
      when Ada.IO_Exceptions.Device_Error | Ada.IO_Exceptions.Use_Error =>
         if Errno /= Epipe then
            Ada.Text_IO.Put_Line
              (Ada.Text_IO.Standard_Error,
               "psmem_ada: " & Strerror (Errno));
            Rc := 1;
         end if;
   end Emit;

   Opts    : Psmem.Args.Options;
   Action  : Psmem.Args.Action_Kind;
   Msg     : Unbounded_String;
   Rep     : Psmem.Scan.Report;
   Err     : Unbounded_String;
   Pretty  : Boolean;
   Width   : Long_Integer;
   Errs    : Unbounded_String;

begin
   --  signal (SIGPIPE, SIG_IGN) keeps a closed pipe from killing us.
   declare
      Ignored : constant System.Address :=
        C_Signal (Sigpipe, Sig_Ign);
   begin
      null;
   end;

   Psmem.Args.Parse (Opts, Action, Msg);

   case Action is
      when Psmem.Args.Bad_Argument =>
         Ada.Text_IO.Put_Line
           (Ada.Text_IO.Standard_Error,
            "psmem_ada: " & To_String (Msg));
         Ada.Text_IO.Put_Line
           (Ada.Text_IO.Standard_Error,
            "run 'psmem_ada --help' for usage");
         Ada.Command_Line.Set_Exit_Status (1);
         return;

      when Psmem.Args.Show_Help =>
         Emit (Psmem.Args.Usage_Text);

      when Psmem.Args.Show_Version =>
         Emit ("psmem_ada " & Psmem.Args.Version & LF);

      when Psmem.Args.Run =>
         Err := To_Unbounded_String (Psmem.Scan.Scan ("/proc", Rep));
         if Length (Err) > 0 then
            Ada.Text_IO.Put_Line
              (Ada.Text_IO.Standard_Error,
               "psmem_ada: " & To_String (Err));
            Ada.Command_Line.Set_Exit_Status (1);
            return;
         end if;

         if Length (Opts.Needle) > 0 then
            Psmem.Scan.Filter_Report (Rep, To_String (Opts.Needle));
         end if;

         if Opts.Json then
            Emit (Psmem.Render.Json (Rep, Opts.Top));
         else
            Pretty := C_Isatty (Stdout_Fd) = 1 and then not No_Color_Set;
            Width := Stdout_Width;
            if Width = 0 then
               Width := Fallback_Width;
            end if;
            Errs := To_Unbounded_String
              (Psmem.Render.Table (Rep, Opts.Top, Width, Pretty));
            if Rep.Skipped > 0 and then C_Geteuid /= 0 then
               Errs := Errs & To_Unbounded_String
                 ("note: skipped "
                  & Ada.Strings.Fixed.Trim
                      (Natural'Image (Rep.Skipped), Ada.Strings.Both)
                  & " process(es) that vanished or were unreadable;"
                  & " run as root for full results" & LF);
            end if;
            Emit (To_String (Errs));
         end if;
   end case;

   Ada.Command_Line.Set_Exit_Status
     (Ada.Command_Line.Exit_Status (Rc));
end Main;
