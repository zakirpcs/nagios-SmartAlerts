#!/usr/bin/perl -w
#
# First we explicitly switch off the Nagios embbeded Perl Interpreter
# nagios: -epn
# ######################## nagios_send_service_mail.pl ################ #
# Date    : Jul 17, 2017                                                #
# Purpose : Script to send out Nagios service e-mails.\n";              #
# Author  : Frank Migge (support at frank4dd dot com), Robert Becht     #
# Help    : http://nagios.fm4dd.com/howto                               #
# Licence : GPL - http://www.fsf.org/licenses/gpl.txt                   #
#           Written for and verified with Nagios version 3.4.1 and up   #
# Help    : ./nagios_send_service_mail.pl -h                            #
#                                                                       #
# Version : 1.0 initial release                                         #
# Version : 1.1 add multipart MIME and logo                             #
# Version : 1.2 cleanup mail body generation code                       #
# Version : 1.3 use environment variables for Nagios data handoff       #
# Version : 1.4 add the performance graph image if available            #
#           this has been implemented for Nagiosgraph v0.9.1            #
# Version : 1.5 add -g for using $CONTACTGROUPMEMBERS$ macro            #
#           enhanced debug, version by Robert Becht                     #
#           the script now reads logo's from file                       #
# Version : 1.7 adding code from the pnp4n notification sister scripts. #
# Version : 1.8 CSS and style enhancements.                             #
# Version : 1.9 FIXED: RRD file handling for nagiosgraph directory structure
# Version : 1.9.1 FIXED: URL encoding to match nagiosgraph (%20 not +)
# Version : 1.9.2 FIXED: Uninitialized $link_id warning when no graph found
# Version : 1.9.3 FIXED: Center alignment for table and graph
# Version : 2.0 Redesigned HTML mail: card layout, inline CSS for mail  #
#           client compatibility, HTML escaping.                        #
# Version : 2.1 English only, language support (-l) removed           #
# Version : 2.2 Compact header, two-column details layout             #
# Version : 2.4 Graph row spans the full table width (same as host)   #
#                                                                       #
# Depends : perl-Mail-Sendmail (Mail::Sendmail)                         #
#           perl-MIME-tools (MIME::Base64)                              #
#           rrdtool-devel                                               #
#           libnetpbm (conversion png-to-jpg)                           #
#           netpbm (see above)                                          #
# ##################################################################### #
use Getopt::Long;
use Mail::Sendmail;
use Digest::MD5 qw(md5_hex);
use MIME::Base64;
use File::Temp;
use RRDs;
use strict;
use warnings;
use vars qw( $logo_id $graph_id $link_id $tmpfile $tbl $var
             %param_vars $elapse $tstamp $tstart $img_get);

# The version of this script
my $Version            ='2.4';
# the sender e-mail address to be seen by recipients
my $mail_sender        = "Nagios Monitoring <fim\@itcbd.com>";
#my $mail_sender        = "Nagios Monitoring <noreply\@ealert.meghnabank.com.bd>";

# The Nagios CGI URL for integrated service links
#my $nagios_cgiurl      = "http://nagios.fm4dd.com/nagios/cgi-bin";
my $nagios_cgiurl      = "http://w4-nagios.itcbd.com/nagios/cgi-bin";
# ########################################################################
# HTML e-mail look & feel.
# Many mail clients (Outlook, Lotus Notes, Gmail app) ignore or strip CSS
# from the <head>, so the layout is table-based and styled inline. The
# <style> block below only adds progressive enhancements (mobile width).
# Change the palette here to re-brand the notification.
# ########################################################################
my $font        = "font-family:'Segoe UI',Roboto,'Helvetica Neue',Arial,sans-serif;";
my $font_mono   = "font-family:Consolas,'Courier New',monospace;";
my $c_page_bg   = "#EEF1F5";   # outer page background
my $c_card_bg   = "#FFFFFF";   # message card background
my $c_brand     = "#004488";   # title / customer bar colour
my $c_text      = "#1F2937";   # main text colour
my $c_muted     = "#6B7280";   # labels, footer text
my $c_border    = "#E5E7EB";   # hairlines
my $c_row_alt   = "#F8FAFC";   # zebra row background
my $c_link      = "#0B63B6";   # hyperlinks
my $c_footer_bg = "#F3F4F6";   # footer background
my $c_debug_hdr = "#374151";   # debug table header bar

my $html_style         = "body {margin:0; padding:0; -webkit-text-size-adjust:100%; -ms-text-size-adjust:100%;}\n"
                       . "img {border:0; outline:none; text-decoration:none;}\n"
                       . "a {color:$c_link;}\n"
                       . "\@media only screen and (max-width:620px) {\n"
                       . "  table.card {width:100% !important;}\n"
                       . "  td.label {white-space:normal !important; width:35% !important;}\n"
                       . "}\n";

my $table_size         = "600";   # card width in px
my $header_size        = "130";   # label column width in px
my $data_size          = "470";   # value column width in px
my $debugtables        = "";

# ########################################################################
# For tests using the -t/--test option, if we want to see Nagiosgraph
# image we need to set a valid host name and service name below.
# ########################################################################
my $test_host          = "localhost";    # existing host in Nagios
my $test_service       = "Current Load"; # existing services in Nagios

# ########################################################################
# Here we set the information where to pick up the RRD data files for the
# optional graph image generation, plus the graph size width x height px
# ########################################################################
#my $ngraph_cgiurl     = "http://nagios.fm4dd.com/nagios/cgi-bin/show.cgi";
my $ngraph_cgiurl      = "http://w4-nagios.itcbd.com/nagios/cgi-bin/show.cgi";
#my $rrd_basedir       = "/srv/app/nagiosgraph/rrd";
my $rrd_basedir        = "/usr/local/nagiosgraph/var/rrd/";
my $graph_img_size     = "500x60";   # canvas size, image fits the full card width
my $graph_bgcolor      = "#FFFFFF";
my $graph_border       = "#E5E7EB";

# ########################################################################
# SMTP related data: If the commandline argument -H/--smtphost was not
# given, we use the provided value in $o_smtphost below as the default.
# If the mailserver requires auth, an example is further down the code.
# ########################################################################
#my $o_smtphost         = "127.0.0.1";
my $o_smtphost         = "10.0.14.40";
#my $domain 	       = "\@fm4dd.com"; # this is only for -g groups
my $domain 	       = "\@itcbd.com"; # this is only for -g groups
my @listaddress        = ();

# ########################################################################
# This is the logo image file, the path must point to a valid JPG, GIF or
# PNG file, i.e. the nagios logo. Best size is rectangular up to 160x80px.
# example: [nagioshome]/share/images/NagiosEnterprises-whitebg-112x46.png
# ########################################################################
#my $logofile = "/var/www/html/fm4dd/images/nagios-mail.gif";
my $logofile = "/var/www/html/fm4dd/images/qcash.png";

# ########################################################################
# Because our mail system being Lotus Notes, which is not supporting PNG
# images, we must convert them from PNG to JPG before we can continue.
# Set $jpg_workaround = true if your mail client has the same trouble.
# ########################################################################
my $jpg_workaround = undef;

# ########################################################################
# Here I define the HTML colour values for each Nagios notification type
# and host state: [ accent colour (badges, top border), light tint (status
# banner background) ]. There is one extra called TEST for sending a test
# e-mail from the cmdline outside of Nagios. DEFAULT is used for anything
# not listed here.
# ########################################################################
my %STATESTYLE = ( 'PROBLEM'           => ['#D92D20','#FEF3F2'],
                   'RECOVERY'          => ['#12B76A','#ECFDF3'],
                   'ACKNOWLEDGEMENT'   => ['#DC8B00','#FFFAEB'],
                   'DOWNTIMESTART'     => ['#2E90FA','#EFF8FF'],
                   'DOWNTIMEEND'       => ['#12B76A','#ECFDF3'],
                   'DOWNTIMECANCELLED' => ['#DC8B00','#FFFAEB'],
                   'FLAPPINGSTART'     => ['#D92D20','#FEF3F2'],
                   'FLAPPINGSTOP'      => ['#12B76A','#ECFDF3'],
                   'FLAPPINGDISABLED'  => ['#DC8B00','#FFFAEB'],
                   'CUSTOM'            => ['#7A5AF8','#F4F3FF'],
                   'TEST'              => ['#2E90FA','#EFF8FF'],
                   'CRITICAL'          => ['#D92D20','#FEF3F2'],
                   'WARNING'           => ['#DC8B00','#FFFAEB'],
                   'OK'                => ['#12B76A','#ECFDF3'],
                   'UNKNOWN'           => ['#7A5AF8','#F4F3FF'],
                   'UP'                => ['#12B76A','#ECFDF3'],
                   'DOWN'              => ['#D92D20','#FEF3F2'],
                   'UNREACHABLE'       => ['#E04F16','#FEF6EE'],
                   'DEFAULT'           => ['#667085','#F2F4F7'] );

# ########################################################################
# Message text labels used in the e-mail body: $label{'A'} (=Customer)
# ########################################################################
my %label = ( 'A' => 'Customer',
              'B' => 'Notification Type',
              'C' => 'Service Name',
              'D' => 'Service Status',
              'E' => 'Service Group',
              'F' => 'Service Data',
              'G' => 'Hostname',
              'H' => 'Hostalias',
              'I' => 'IP Address',
              'J' => 'Hostgroup',
              'K' => 'Event Time',
              'L' => 'Author',
              'M' => 'Comment',
              'N' => 'Nagios Monitoring System Notification',
              'O' => 'Generated by Nagios, the OpenSource monitoring solution' );

####### Global Variables - No changes necessary below this line ##########
my $o_hostfunction     = $ENV{NAGIOS__HOSTSERVERFUNCTION};
# Nagios notification type, i.e. PROBLEM
my $o_notificationtype = $ENV{NAGIOS_NOTIFICATIONTYPE};
# Nagios notification author (if avail.)
my $o_notificationauth = $ENV{NAGIOS_NOTIFICATIONAUTHOR};
# Nagios notification comment (if avail.)
my $o_notificationcmt  = $ENV{NAGIOS_NOTIFICATIONCOMMENT};
# Nagios service description
my $o_servicedesc      = $ENV{NAGIOS_SERVICEDESC};
# Nagios service state
my $o_servicestate     = $ENV{NAGIOS_SERVICESTATE};
# Nagios service group the service belongs to
my $o_servicegroup     = $ENV{NAGIOS_SERVICEGROUPNAME};
# Nagios monitored host name
my $o_hostname         = $ENV{NAGIOS_HOSTNAME};
# Nagios monitored host alias
my $o_hostalias        = $ENV{NAGIOS_HOSTALIAS};
# Nagios host group the host belongs to
my $o_hostgroup        = $ENV{NAGIOS_HOSTGROUPNAME};
# Nagios monitored host IP address
my $o_hostaddress      = $ENV{NAGIOS_HOSTADDRESS};
# Nagios service check output data
my $o_serviceoutput    = $ENV{NAGIOS_SERVICEOUTPUT};
# Nagios date when the event was recorded
my $o_datetime         = $ENV{NAGIOS_LONGDATETIME};
# The recipients defined in $CONTACTEMAIL$
my $o_to_recipients    = $ENV{NAGIOS_CONTACTEMAIL};
# Modified by Robert Becht for using $CONTACTGROUPEMEMBERS$ in nagios.conf
my $recipient_group    = $ENV{NAGIOS_CONTACTGROUPMEMBERS};

# The next variables are provided through args
my $o_to_group         = undef; # this flag is only set with the -g option
my $o_cc_recipients    = undef; # The recipients defined in $CONTACTADDRESS1$
my $o_bcc_recipients   = undef; # The recipients defined in $CONTACTADDRESS2$
my $o_format           = "text";# The e-mail output format (default: text)
my $o_addurl           = undef; # flag to add Nagios GUI URLs to HTML e-mails
my $o_customer         = undef; # Company name and contract number for service providers
my $o_help             = undef; # We want help
my $o_verb             = undef; # verbose mode
my $o_version          = undef; # print version
my $o_test             = undef; # generate a test message

# These variables are used in various subroutines
my $text_msg           = undef; # the plaintext notification
my $html_msg           = undef; # the HTML-formatted notification
my $graphfile          = undef; # if we generate graphs, the tmp file location
my $logo_img           = undef; # base64-encoded logo
my $logo_type          = undef; # logo image file format (jpg, gif, or png)
my $graph_img          = undef; # base64-encoded graph
my $graph_type         = undef; # graph image file format (jpg, gif, or png)
my $boundary           = undef; # unique string for multi-part emails
my %mail;

# $empty_img is a base64-encoded, white 1x1 pixel gif image, we
# use it if the logo or the Nagiosgraph data cannot be found.
my $empty_img          = "R0lGODlhAQABAJEAAAAAAP///////wAAACH5BAEAAAIALAAAAAABAAEAAAICTAEAOw==";

# $link_img is base64-encoded image representing a graph, and used as a icon
# to have a clickable link back to Nagiosgraph.
my $link_img           = "R0lGODlhFAAQAKIAAMy2vFxaXOTW1MSmnPz29JxKVLR+hKyipCwAAAAAFAAQAAAD"
                       . "eRi63E4QQCFmHcZIBYkkwkcJmTAARdB9aAVQWmUoR12jhVEPxWDzKpBEUEB5MJ4K"
                       . "gRMBFUynp6cTKKwImldv0IQodLYtwJCz2RSDgQmgHhqUn6VqjBlZunJI7x26g5Q0"
                       . "GDk+ZgcAZgBMWENKFBNUQVNCEUoHkA6YDgkAOw==";
my $link_type          = "gif";

# ########################################################################
# subroutine defintions below
# ########################################################################

# ########################################################################
# p_version returns the program version
# ########################################################################
sub p_version { print "$0 nagios_send_service_mail.pl version : $Version\n"; }

# ########################################################################
# print_usage returns the program usage
# ########################################################################
sub print_usage {
    print "Usage: $0 [-v] [-V] [-h] [-t] [-H <SMTP host>] [-p <customername>]
       [-r <to_recipients> or -g <to_group>] [-c <cc_recipients>] [-b <bcc_recipients>]
       [-f <text|html|multi|graph>] [-u]\n";
}

# ########################################################################
# help returns the program help message
# ########################################################################
sub help {
   print "\nNagios e-mail notification script for service events, version ",$Version,"\n";
   print "This version was developed for inclusion of Nagiosgraph performance graphs.\n";
   print "GPL licence, (c)2012 Frank Migge\n\n";
   print_usage();
   print <<EOT;

This script takes over Nagios e-mail notifications by receiving the Nagios state
information, formatting the e-mail and sending it out through an SMTP gateway.

-v, --verbose
    print extra debugging information
-V, --version
    prints version number
-h, --help
    print this help message
-t, --test
    generates a test message together with -r, --to-recipients
-H, --smtphost=HOST
    name or IP address of SMTP gateway
-p, --customer="customer name and contract #"
  optionally, add the customer name and contract for service providers
-r, --to-recipients
   override the Nagios-provided \$CONTACTEMAIL\$ list of to: recipients
-g, --to-group-recipients \$CONTACTGROUPMEMBERS\$
    instead of -r, use the list of contactgroup members and complete the mail
    address with the hard defined \$domain in this script. This is only possible
    when the contact name "abcd" works under the address "abcd\@domain".
-c, --cc-recipients
    the Nagios-provided \$CONTACTADDRESS1\$ list of cc: recipients
-b, --bcc-recipients
    the Nagios-provided \$CONTACTADDRESS2\$ list of bcc: recipients
-f, --format='text|html|multi|graph'
    the email format to generate: plain ASCII text, HTML, multipart S/MIME with
    a logo, or multipart S/MIME - adding the Nagiosgraph performance graph image
-u, --addurl
   this adds URL's to the Nagios web GUI for check status, host and hostgroup
   views into the html mail, requires -f html, multi or graph

Extra: Additional debug output can be generated. Within Nagios, select a host
       and choose "Send custom host notification". Entering text, including the
       keyword "email-debug" into the "Comment" field will add additional tables
       containing a list of values for important Nagios and script variables.

EOT
}

# ########################################################################
# verb creates verbose output
# ########################################################################
sub verb { my $t=shift; print $t,"\n" if defined($o_verb); }

# ########################################################################
# unique content ID are needed for multipart messages with inline logos
# ########################################################################
sub create_content_id {
  my $unique_string  = rand(100);
  $unique_string     = $unique_string . substr(md5_hex(time()),0,23);
  $unique_string     =~ s/(.{5})/$1\./g;
  my $content_id     = qq(part.${unique_string}\@) . "MAIL";
  $unique_string     = undef;
  return $content_id;
}

# ########################################################################
# create_boundary creates the S/MIME multipart boundary strings
# ########################################################################
sub create_boundary {
  my $unique_string  = substr(md5_hex(time()),0,24);
  $boundary          = '======' . $unique_string ;
  $unique_string     = undef;
}

sub unknown_arg {
  print_usage();
  exit -1;
}

# ########################################################################
# create_address from the groupmembers list (Add by Robert Becht)
# ########################################################################
sub create_address {
  chomp($recipient_group);
  my @mlist = split(",",$recipient_group);
  foreach (@mlist) {
    my $maddress = "$_"."$domain";
    push(@listaddress,$maddress);
  }
  $recipient_group = join(",",@listaddress);
  return ($recipient_group);
}

# ########################################################################
# check_options checks and processes the commandline options given
# ########################################################################
sub check_options {
  Getopt::Long::Configure ("bundling");
  GetOptions(
      'v'     => \$o_verb,            'verbose'           => \$o_verb,
      'V'     => \$o_version,         'version'           => \$o_version,
      'h'     => \$o_help,            'help'              => \$o_help,
      't'     => \$o_test,            'test'              => \$o_test,
      'H:s'   => \$o_smtphost,        'smtphost:s'        => \$o_smtphost,
      'p:s'   => \$o_customer,        'customer:s'        => \$o_customer,
      'r:s'   => \$o_to_recipients,   'to-recipients:s'   => \$o_to_recipients,
      'g:s'   => \$o_to_group,	    'to-group-recipients' => \$o_to_group,
      'c:s'   => \$o_cc_recipients,   'cc-recipients:s'   => \$o_cc_recipients,
      'b:i'   => \$o_bcc_recipients,  'bcc-recipients:s'  => \$o_bcc_recipients,
      'f:s'   => \$o_format,          'format:s'          => \$o_format,
      'u'     => \$o_addurl,          'addurl'            => \$o_addurl
  ) or unknown_arg();

  # Basic checks
  if (defined ($o_help)) { help(); exit 0};
  if (defined($o_version)) { p_version(); exit 0};
  if ((! defined($o_to_recipients)) && (! defined($o_to_group))) { # no recipients provided
    print "Error: no recipients have been provided\n"; print_usage(); exit -1}
  else {
    if (! defined($o_to_group)) {
      %mail = ( To     => $o_to_recipients,
                From   => $mail_sender,
                Sender => $mail_sender ); }
    else {
      &create_address;
      %mail = ( To     => $recipient_group,
                From   => $mail_sender,
                Sender => $mail_sender ); }
  }

  if ( $o_format ne "text"  && $o_format ne "html"
    && $o_format ne "multi" && $o_format ne "graph") # wrong mail format
    { print "Error: wrong e-mail format.\n"; print_usage(); exit -1}

  if (defined($o_addurl) && $o_format eq "text")
    { print "Error: cannot add URL's to text.\n"; print_usage(); exit -1}
  if (defined($o_test)) { create_test_data(); };
}

# ########################################################################
# if -t or --test, we need to create sample test data to for sending out.
# Most data is hardcoded. For graph generation, host and service names
# must be valid so the script can pick up the graph image from PNP4Nagios.
# ########################################################################
sub create_test_data {
  if (! defined($o_customer)){         $o_customer         = "ACME Corporation";}
  if (! defined($o_notificationtype)){ $o_notificationtype = "TEST";}
  if (! defined($o_servicestate)){     $o_servicestate     = "UNKNOWN";}
  if (! defined($o_hostname)){         $o_hostname         = $test_host;}
  if (! defined($o_hostalias)){        $o_hostalias        = "Test host alias (placeholder)";}
  if (! defined($o_hostaddress)){      $o_hostaddress      = "127.0.0.1";}
  if (! defined($o_hostgroup)){        $o_hostgroup        = "Linux Servers";}
  if (! defined($o_servicedesc)){      $o_servicedesc      = $test_service;}
  if (! defined($o_servicegroup)){     $o_servicegroup     = "performance checks";}
  if (! defined($o_datetime)){         $o_datetime         = `date`;}
  if (! defined($o_serviceoutput)){    $o_serviceoutput    = "Test output for this service";}
  if (! defined($o_notificationauth)){ $o_notificationauth = "John Doe";}
  # Setting the keyword "email-debug" in the notification comment below triggers the creation of debug tables
  if (! defined($o_notificationcmt)){  $o_notificationcmt  = "Service notification test message including email-debug";}
}

# ########################################################################
# Create a plaintext message -> $text_msg
# ########################################################################
sub create_message_text {
  $text_msg = $label{'N'}."\n"
            . "=====================================\n\n";

  # if customer name was given for service providers, display it here
  if ( defined($o_customer)) {
    $text_msg .= $label{'A'} . ": $o_customer\n";
  }

  $text_msg .=$label{'B'} . ": $o_notificationtype\n"
            . $label{'C'} . ": $o_servicedesc\n"
            . $label{'D'} . ": $o_servicestate\n"
            . $label{'E'} . ": $o_servicegroup\n"
            . $label{'F'} . ": $o_serviceoutput\n\n"
            . $label{'G'} . ": $o_hostname\n"
            . $label{'H'} . ": $o_hostalias\n"
            . $label{'I'} . ": $o_hostaddress\n"
            . $label{'J'} . ": $o_hostgroup\n"
            . $label{'K'} . ": $o_datetime\n\n";

  # if author and comment data has been passed from Nagios
  # and these variables have content, then we add two more columns
  if ( ( defined($o_notificationauth) && defined($o_notificationcmt) ) &&
       ( ($o_notificationauth ne "") && ($o_notificationcmt ne "") ) ) {
    $text_msg .= $label{'L'} . ": $o_notificationauth\n"
              .  $label{'M'} . ": $o_notificationcmt\n\n";

  }

  $text_msg .= "-------------------------------------\n"
            . $label{'O'} . "\n";
}

# ########################################################################
# HTML helper functions
# ########################################################################

# html_escape() makes Nagios data (plugin output, comments) safe to embed
sub html_escape {
  my $s = shift;
  return '' unless defined($s);
  $s =~ s/&/&amp;/g;
  $s =~ s/</&lt;/g;
  $s =~ s/>/&gt;/g;
  $s =~ s/"/&quot;/g;
  return $s;
}

# state_style() returns (accent colour, tint colour) for a type or state
sub state_style {
  my $key = shift;
  $key = '' unless defined($key);
  $key =~ s/^\s+|\s+$//g;
  return @{ $STATESTYLE{uc($key)} || $STATESTYLE{'DEFAULT'} };
}

# html_badge() returns a coloured pill for a notification type or state
sub html_badge {
  my $text = shift;
  return '' unless (defined($text) && $text ne '');
  my ($accent) = state_style($text);
  return "<span style=\"$font display:inline-block; padding:2px 8px; margin:0 0 0 4px; "
       . "border-radius:10px; background-color:$accent; color:#FFFFFF; font-size:10px; "
       . "font-weight:bold; letter-spacing:0.6px; text-transform:uppercase;\">"
       . html_escape($text) . "</span>";
}

# html_link() returns a styled hyperlink, the URL gets HTML-escaped
sub html_link {
  my ($url, $text) = @_;
  $url =~ s/&/&amp;/g;
  return "<a href=\"$url\" style=\"color:$c_link; text-decoration:none; font-weight:bold;\">$text</a>";
}

# html_row() returns one zebra-striped label/value row of a details table
sub html_row {
  my ($label, $value, $idx) = @_;
  my $bg = ($idx % 2) ? $c_row_alt : '#FFFFFF';
  return "<tr>\n"
       . "  <td class=\"label\" width=\"$header_size\" valign=\"top\" style=\"$font width:${header_size}px; "
       . "padding:4px 10px; background-color:$bg; border-bottom:1px solid $c_border; color:$c_muted; "
       . "font-size:11px; font-weight:bold; white-space:nowrap;\">$label</td>\n"
       . "  <td valign=\"top\" style=\"$font padding:4px 10px; background-color:$bg; "
       . "border-bottom:1px solid $c_border; color:$c_text; font-size:12px; line-height:1.35; "
       . "word-break:break-word;\">$value</td>\n"
       . "</tr>\n";
}

# ------------------------------------------------------------------------
# Two-column details layout: [label | value | label | value] per row.
# Widths add up to the 600px card: 92 + 208 + 92 + 208
# ------------------------------------------------------------------------
my $lbl2_w = 92;
my $val2_w = 208;

sub html_lbl_cell {
  my ($text, $bg, $extra) = @_;
  $extra = '' unless defined($extra);
  return "  <td class=\"label\" width=\"$lbl2_w\" valign=\"top\" style=\"$font width:${lbl2_w}px; "
       . "padding:4px 8px 4px 10px; background-color:$bg; border-bottom:1px solid $c_border; $extra"
       . "color:$c_muted; font-size:11px; font-weight:bold; white-space:nowrap;\">$text</td>\n";
}

sub html_val_cell {
  my ($value, $bg, $colspan) = @_;
  my $span = $colspan ? " colspan=\"$colspan\"" : " width=\"$val2_w\"";
  my $w    = $colspan ? "" : "width:${val2_w}px; ";
  return "  <td$span valign=\"top\" style=\"$font ${w}padding:4px 10px 4px 4px; background-color:$bg; "
       . "border-bottom:1px solid $c_border; color:$c_text; font-size:12px; line-height:1.35; "
       . "word-break:break-word;\">$value</td>\n";
}

# html_row2() returns one row holding two label/value pairs
sub html_row2 {
  my ($l1, $v1, $l2, $v2, $idx) = @_;
  my $bg = ($idx % 2) ? $c_row_alt : '#FFFFFF';
  return "<tr>\n" . html_lbl_cell($l1, $bg) . html_val_cell($v1, $bg)
       . html_lbl_cell($l2, $bg, "border-left:1px solid $c_border; ") . html_val_cell($v2, $bg)
       . "</tr>\n";
}

# html_row_full() returns one label/value row spanning the full width
sub html_row_full {
  my ($l, $v, $idx) = @_;
  my $bg = ($idx % 2) ? $c_row_alt : '#FFFFFF';
  return "<tr>\n" . html_lbl_cell($l, $bg) . html_val_cell($v, $bg, 3) . "</tr>\n";
}

# html_table_open() opens a bordered, rounded details table
sub html_table_open {
  return "<table role=\"presentation\" width=\"100%\" cellpadding=\"0\" cellspacing=\"0\" border=\"0\" "
       . "style=\"border-collapse:collapse; border-spacing:0;\">\n";
}

# ########################################################################
# Create a HTML message -> $html_msg, per flags include URL's and IMG's
# ########################################################################
sub create_message_html {
  my ($accent, $tint) = state_style($o_servicestate);
  my $idx        = 0;
  my $hostname_e = html_escape($o_hostname);
  my $service_e  = html_escape($o_servicedesc);
  my $title      = html_escape($label{'N'});

  # ---- document head and outer page wrapper ---------------------------
  $html_msg = "<!DOCTYPE html>\n"
            . "<html><head>\n"
            . "<meta http-equiv=\"Content-Type\" content=\"text/html; charset=utf-8\">\n"
            . "<meta name=\"viewport\" content=\"width=device-width, initial-scale=1.0\">\n"
            . "<title>$title</title>\n"
            . "<style type=\"text/css\">\n$html_style</style>\n"
            . "</head>\n"
            . "<body style=\"margin:0; padding:0; background-color:$c_page_bg;\">\n"
            . "<table role=\"presentation\" width=\"100%\" cellpadding=\"0\" cellspacing=\"0\" border=\"0\" "
            . "bgcolor=\"$c_page_bg\" style=\"background-color:$c_page_bg;\">\n"
            . "<tr><td align=\"center\" style=\"padding:10px 6px;\">\n\n"

  # ---- message card ---------------------------------------------------
            . "<table role=\"presentation\" class=\"card\" width=\"$table_size\" cellpadding=\"0\" "
            . "cellspacing=\"0\" border=\"0\" style=\"width:${table_size}px; max-width:${table_size}px; "
            . "background-color:$c_card_bg; border:1px solid $c_border; border-radius:6px; "
            . "border-collapse:separate; border-spacing:0; overflow:hidden; text-align:left;\">\n";

  # ---- compact header: logo | title + service summary | badges ---------
  $html_msg .= "<tr><td style=\"background-color:$tint; padding:8px 12px; border-bottom:3px solid $accent;\">\n"
            .  "<table role=\"presentation\" width=\"100%\" cellpadding=\"0\" cellspacing=\"0\" border=\"0\"><tr>\n";

  if ($o_format eq "multi" || $o_format eq "graph") {
    $logo_id   = create_content_id();
    $html_msg .= "<td width=\"1\" valign=\"middle\" style=\"padding-right:10px;\">"
              .  "<img src=\"cid:$logo_id\" alt=\"Logo\" height=\"40\" style=\"display:block; height:40px; "
              .  "max-height:40px; max-width:100px; width:auto; border:0;\"></td>\n";
  }

  $html_msg .= "<td valign=\"middle\" style=\"$font\">"
            .  "<div style=\"$font color:$c_brand; font-size:13px; font-weight:bold;\">$title</div>"
            .  "<div style=\"$font color:$c_text; font-size:15px; font-weight:bold; margin-top:1px;\">$service_e"
            .  " <span style=\"color:$c_muted; font-size:12px; font-weight:normal;\">on $hostname_e</span></div></td>\n"
            .  "<td valign=\"middle\" align=\"right\" style=\"white-space:nowrap;\">"
            .  html_badge($o_notificationtype) . html_badge($o_servicestate) . "</td>\n"
            .  "</tr></table>\n"
            .  "</td></tr>\n";

  # ---- optional customer bar -------------------------------------------
  if (defined($o_customer)) {
    $html_msg .= "<tr><td style=\"$font background-color:$c_brand; color:#FFFFFF; padding:3px 12px; "
              .  "font-size:11px;\"><span style=\"opacity:0.8;\">" . html_escape($label{'A'})
              .  ":</span> <b>" . html_escape($o_customer) . "</b></td></tr>\n";
  }

  # ---- details table: two label/value pairs per row ---------------------
  $html_msg .= "<tr><td style=\"padding:0;\">\n" . html_table_open();

  my $type_val  = "<span style=\"font-weight:bold;\">" . html_escape($o_notificationtype) . "</span>";
  my $state_val = "<span style=\"color:$accent; font-weight:bold;\">" . html_escape($o_servicestate) . "</span>";

  # The Servicegroup URL shows the service group table listing of the hosts that have this service
  my $sgroup_val = html_escape($o_servicegroup);
  if (defined($o_addurl) && defined($o_servicegroup) && $o_servicegroup ne '') {
    $sgroup_val = html_link("$nagios_cgiurl/status.cgi?servicegroup=" . urlencode($o_servicegroup)
                . "&style=overview", $sgroup_val);
  }

  # The Hostname URL shows the host and all services underneath it
  my $host_val = $hostname_e;
  if (defined($o_addurl)) {
    $host_val = html_link("$nagios_cgiurl/status.cgi?host=" . urlencode($o_hostname) . "&style=detail", $hostname_e);
  }
  my $ip_val = "<span style=\"$font_mono\">" . html_escape($o_hostaddress) . "</span>";

  # The Hostgroup URL shows the hostgroup table listing for all hosts that belong to it
  my $group_val = html_escape($o_hostgroup);
  if (defined($o_addurl)) {
    $group_val = html_link("$nagios_cgiurl/status.cgi?hostgroup=" . urlencode($o_hostgroup) . "&style=overview", $group_val);
  }

  # The ServiceOutput URL shows the full service details and management commands
  my $output_val = "<span style=\"$font_mono font-size:12px;\">" . html_escape($o_serviceoutput) . "</span>";
  if (defined($o_addurl)) {
    $output_val = html_link("$nagios_cgiurl/extinfo.cgi?type=2&host=" . urlencode($o_hostname)
                . "&service=" . urlencode($o_servicedesc), $output_val);

    # If the graph image wasn't empty, We add an additional link for Nagiosgraph
    if ($o_format eq "graph" && $graph_type ne "gif") {
      $link_id    = create_content_id();
      my $ng_url  = "$ngraph_cgiurl?host=" . urlencode($o_hostname)
                  . "&service=" . urlencode($o_servicedesc) . "&geom=" . $graph_img_size;
      $ng_url     =~ s/&/&amp;/g;
      $output_val = "<a href=\"$ng_url\" title=\"Nagiosgraph\"><img src=\"cid:$link_id\" alt=\"Graph\" "
                  . "align=\"right\" style=\"float:right; margin:0 0 2px 8px; border:0;\"></a>" . $output_val;
    }
  }

  # Author and comment are only shown if Nagios passed both with content
  my $has_ack = ( defined($o_notificationauth) && defined($o_notificationcmt) &&
                  $o_notificationauth ne "" && $o_notificationcmt ne "" );

  $html_msg .= html_row2($label{'B'}, $type_val,  $label{'D'}, $state_val, $idx++);
  $html_msg .= html_row2($label{'C'}, "<b>$service_e</b>", $label{'E'}, $sgroup_val, $idx++);
  $html_msg .= html_row2($label{'G'}, $host_val,  $label{'H'}, html_escape($o_hostalias), $idx++);
  $html_msg .= html_row2($label{'I'}, $ip_val,    $label{'J'}, $group_val, $idx++);
  if ($has_ack) {
    $html_msg .= html_row2($label{'K'}, "<span style=\"white-space:nowrap;\">" . html_escape($o_datetime) . "</span>",
                           $label{'L'}, html_escape($o_notificationauth), $idx++);
  } else {
    $html_msg .= html_row_full($label{'K'}, html_escape($o_datetime), $idx++);
  }
  $html_msg .= html_row_full($label{'F'}, $output_val, $idx++);
  if ($has_ack) {
    $html_msg .= html_row_full($label{'M'}, "<i>" . html_escape($o_notificationcmt) . "</i>", $idx++);
  }

  # performance graph as the last row of the table (graph format only)
  if (defined($graph_img) && $o_format eq "graph") {
    $graph_id = create_content_id();
    if ($graph_type ne "gif") {
      my $graph_val = "<div style=\"border:1px solid $c_border; border-radius:4px; padding:2px; "
                    . "background-color:$graph_bgcolor; text-align:center;\">"
                    . "<img src=\"cid:$graph_id\" alt=\"Performance graph\" style=\"display:block; "
                    . "margin:0 auto; max-width:100%; height:auto; border:0;\"></div>";
      # no label cell: the graph spans all four columns of the table
      my $bg = ($idx++ % 2) ? $c_row_alt : '#FFFFFF';
      $html_msg .= "<tr><td colspan=\"4\" style=\"padding:4px 6px; background-color:$bg; "
                .  "border-bottom:1px solid $c_border;\">$graph_val</td></tr>\n";
    }
  }

  $html_msg .= "</table>\n</td></tr>\n";

  # ---- empty graph (no RRD data): keep the 1x1 px image part referenced -
  if (defined($graph_img) && $o_format eq "graph" && $graph_type eq "gif") {
    $html_msg .= "<tr><td style=\"font-size:0; line-height:0;\">"
              .  "<img src=\"cid:$graph_id\" width=\"1\" height=\"1\" alt=\"\" style=\"display:block; border:0;\">"
              .  "</td></tr>\n";
  }

  # ---- footer ----------------------------------------------------------
  $html_msg .= "<tr><td style=\"$font background-color:$c_footer_bg; border-top:1px solid $c_border; "
            .  "padding:5px 12px; text-align:center; font-size:10px; color:$c_muted;\">"
            .  html_escape($label{'O'}) . "</td></tr>\n"
            .  "</table>\n";   # end of message card

  # add the extra debugtables if verbose output had been requested,
  # or if the notification command contains the keyword "email-debug"
  if (defined($o_notificationcmt) && ($o_notificationcmt =~ m/email-debug/i)
  || defined($o_verb)) {
    &create_debugtable;
    $html_msg .= $debugtables;
  }

  # End HTML message definition (close the outer page wrapper)
  $html_msg .= "\n</td></tr></table>\n</body></html>\n";
}

# #######################################################################
# urlencode() URL encode a string to match nagiosgraph's encoding
# #######################################################################
sub urlencode {
  my $urldata = $_[0];

  # First, encode special characters the way nagiosgraph does
  $urldata =~ s/([^a-zA-Z0-9_.-])/sprintf("%%%02X", ord($1))/eg;

  return $urldata;
}

# ########################################################################
# b64encode_image(filename) converts a existing binary source image file
# into a base64-image string.
# ########################################################################
sub b64encode_img {
  my($inputfile) = @_;
  open (IMG, $inputfile) or verb("b64encode_img: Cannot read source image file: $inputfile - $!");
  binmode IMG; undef $/;
  my $b64encoded_img = encode_base64(<IMG>);
  close IMG;
  verb("b64encode_img: completed conversion of source image file: $inputfile - $!");
  return $b64encoded_img;
}

# #######################################################################
# hashcolor() Choose a color for the Nagiosgraph RRD service
# #######################################################################
sub hashcolor {
  my $c=0;
  map{$c=(51*$c+ord)%(216)}split//,"$_[0]x";
  my $i = 0;
  my $n = 0;
  my $m = 0;
  my @h=(51*int $c/36,51*int $c/6%6,51*($c%6));
  for$i(0..2){$m=$i if$h[$i]<$h[$m];$n=$i if$h[$i]>$h[$n]}
  $h[$m]=102if$h[$m]>102;$h[$n]=153if$h[$n]<153;
  $c=sprintf"%06X",$h[2]+$h[1]*256+$h[0]*16**4;
  return $c;
}

# #######################################################################
# dbfilelist() Get list of matching Nagiosgraph RRD files
# #######################################################################
sub dbfilelist {
  my($host,$service, $rrddir) = @_;
  my $hs;

  # Remove trailing slash if present
  $rrddir =~ s/\/$//;

  # New style, files inside a <hostname> directory
  my $host_dir = $rrddir . "/" . $host;

  # URL encode the service name to match nagiosgraph file naming
  my $encoded_service = urlencode($service);
  $hs = $encoded_service . "___";

  verb("sub dbfilelist: Checking files inside directory: ".$host_dir." looking for prefix: ".$hs);

  my @rrd = ();

  # Check if directory exists
  if (! -d $host_dir) {
    verb("sub dbfilelist: Directory $host_dir does not exist");
    return @rrd;
  }

  # Open directory safely
  if (!opendir DH, $host_dir) {
    verb("sub dbfilelist: Cannot open directory $host_dir - $!");
    return @rrd;
  }

  # Read directory and filter files matching the pattern
  my @files = readdir DH;
  closedir DH;

  # Filter files that match the service pattern
  foreach my $file (@files) {
    if ($file =~ /^${hs}(.+)\.rrd$/) {
      push @rrd, $1;
      verb("sub dbfilelist: Found data source: $1 from file: $file");
    }
  }

  verb("sub dbfilelist: We found number of data sources: ".scalar(@rrd));
  return @rrd;
}

# #######################################################################
# graphinfo() Find graphs and values in Nagiosgraph
# #######################################################################
sub graphinfo {
  my($host,$service,$rrddir) = @_;
  my(@rrd,$ds,$f,$dsout,@values,$hs,%H,%R);

  # Remove trailing slash if present
  $rrddir =~ s/\/$//;

  # URL encode the service name
  my $encoded_service = urlencode($service);
  $hs = $encoded_service . "___";

  # Build the full path to the host directory
  my $host_dir = $rrddir . "/" . $host;

  verb("sub graphinfo: Looking for files in: $host_dir with prefix: $hs");

  # Determine which files to read lines from
  my @ds_list = dbfilelist($host, $service, $rrddir);

  # Build the file list with proper paths
  @rrd = map {{
    file => $host . "/" . $hs . $_ . ".rrd"
  }} @ds_list;

  # we stop processing here if we could not find a file
  if (@rrd < 1) {
    verb("sub graphinfo: Could not find any graph file for $host/$service");
    return undef;
  } else {
    verb("sub graphinfo: Found " . scalar(@rrd) . " graph files for $host/$service");
  }

  for $f ( @rrd ) {
    unless ( $f->{line} ) {
      my $full_path = $rrddir . "/" . $f->{file};
      verb("sub graphinfo: Reading RRD info from: $full_path");
      $ds = RRDs::info $full_path;
      if (RRDs::error) {
        verb("sub graphinfo: RRDs::info ERR " . RRDs::error);
        next;
      }

      map { $f->{line}{$_} = 1}
      grep {!$H{$_}++}
      map { /ds\[(.*)\]/; $1 }
      grep /ds\[(.*)\]/,
      keys %$ds;
    }
    verb("sub graphinfo: DS $f->{file} lines: " . join ', ', keys %{ $f->{line} } );
  }
  return \@rrd;
}

# #######################################################################
# rrdline() Generate the Nagiosgraph RRD parameters to produce a graph
# #######################################################################
sub rrdline {
  my($host,$service,$geom,$G,$rrddir,$tmpfile) = @_;
  my($g,$f,$v,$c,@ds);
  my $directory = $rrddir;

  # Remove trailing slash if present
  $directory =~ s/\/$//;

  @ds = ($tmpfile, '-a', 'PNG', '-t', $service);
  push @ds,  "--border=1",
             "--color=BACK$graph_bgcolor",
             "--color=SHADEA$graph_border",
             "--color=SHADEB$graph_border";

  # Identify where to pull data from and what to call it
  for $g ( @$G ) {
    $f = $g->{file};
    verb("rrdline: file=$f");

    # Compute the longest label length
    my $longest = (sort map(length,keys(%{ $g->{line} })))[-1];
    $longest = 10 unless defined($longest); # Default if no lines found

    for $v ( sort keys %{ $g->{line} } ) {
      $c = hashcolor($v);
      verb("rrdline: file=$f line=$v color=$c");
      my $sv = "$v";
      my $label = sprintf("%-${longest}s", $sv);
      push @ds , "DEF:$sv=$directory/$f:$v:AVERAGE"
               , "LINE2:${sv}#$c:$label";
      my $format = '%6.2lf%s';

      # Graph labels
      push @ds, "GPRINT:$sv:MAX:Max\\: $format"
              , "GPRINT:$sv:AVERAGE:Avg\\: $format"
              , "GPRINT:$sv:MIN:Min\\: $format"
              , "GPRINT:$sv:LAST:Cur\\: ${format}\\n";
    }
  }

  # Dimensions of graph if geom is specified
  if ( $geom ) {
    my($w,$h) = split 'x', $geom;
    push @ds, '-w', $w, '-h', $h;
  }
  return @ds;
}

# #######################################################################
# create_graph_img() tries to create a base64-encoded performance graph
# image. It takes the hostname and servicename and tries to find a
# matching RRD file according to the Nagiosgraphs layout. If there is one,
# queries the RRD information and graphs the last 24 hours similar to
# Nagiosgraph.
# #######################################################################
sub create_graph_image {
  use FileHandle;
  my $G = undef;

  verb("create_graph_image: Attempting to create graph for $o_hostname/$o_servicedesc");
  verb("create_graph_image: RRD base directory: $rrd_basedir");

  # Figure out the correct RRD db files and their line labels
  $G = graphinfo($o_hostname,$o_servicedesc,$rrd_basedir);

  # if we could not find RRD data, we return the empty $graph_img
  if(! defined($G)) {
    verb("create_graph_image: Cannot generate the Nagiosgraph image file - no RRD data found");
    # In this case, we use the 1x1px empty image and return
    $graph_type = "gif";
    $graph_img = $empty_img;
    verb("create_graph_image: Returning empty image file, format: ".$graph_type."\n");
    return $graph_img;
  }

  # generate temporary graph file
  my $fhandle = File::Temp->new(UNLINK =>1) or verb("create_graph_image: Cannot create temporary image file.");
  $fhandle->autoflush(1);
  $tmpfile = $fhandle->filename;

  my @ds = rrdline($o_hostname,$o_servicedesc,$graph_img_size,$G,$rrd_basedir,$tmpfile);
  verb("create_graph_image: RRDs::graph ". join ' ', @ds);

  RRDs::graph(@ds);
  if (RRDs::error) {
    verb("create_graph_image: RRDs::graph ERR " . RRDs::error);
    $graph_type = "gif";
    $graph_img = $empty_img;
    return $graph_img;
  }

  # Because our mail system being Lotus Notes, which is not supporting PNG
  # images, we must convert them from PNG to JPG before we can continue.
  # Set $jpg_workaround = true if your mail client has the same trouble.
  if (defined($jpg_workaround)) {
    my $tmpfile_new = $tmpfile.".jpg";
    `pngtopnm $tmpfile | pnmtojpeg >$tmpfile_new`;
    `mv $tmpfile_new $tmpfile`;
    $graph_type = "jpg";
  }
  else { $graph_type = "png"; }

  # Since the graph images are raw png files, we need to encode them
  $graph_img = b64encode_img($tmpfile);
  verb("create_graph_image: Encoded Nagiosgraph image file, format: ".$graph_type."\n");

  return $graph_img;
}

# ########################################################################
# set_subject() returns the e-mail subject line
# ########################################################################
sub set_subject {
  return "Nagios: $o_notificationtype service $o_servicedesc on $o_hostname ($o_hostgroup) is $o_servicestate";
}

# #######################################################################
# main
# #######################################################################
check_options();
if (! defined ($o_notificationtype) && ! defined($o_test)) {
  p_version();
  print "\nError, no notification type available. Are you trying to send a test message?\n";
  print "For a manual test from the commandline, we need to give the -t option.\n";
  exit -1;
}

$mail{Cc}   = $o_cc_recipients if ($o_cc_recipients);
$mail{Bcc}  = $o_bcc_recipients if ($o_bcc_recipients);
$mail{smtp} = $o_smtphost;
$mail{subject} = set_subject();

# If the mail server requires authentication, try this line:
# $mail{auth} = {user => "<username>", password => "<mailpw>", method => "LOGIN PLAIN", required => 1};

if ($o_format eq "graph") {
  verb("main: trying to create the Nagiosgraph image.");
  $graph_img = create_graph_image();
}

if ($o_format eq "multi" || $o_format eq "graph") {
  verb("main: Sending HTML email with inline logo.");

  # check if the logo file exists
  if (-e $logofile) {
    # In e-mails, images need to be base64 encoded, we encode the logo here
    $logo_img = b64encode_img($logofile);
    # extract the image format from the file extension
    $logo_type = ($logofile =~ m/([^.]+)$/)[0];
    verb("main: Converted inline logo to base64 and set type to $logo_type.");
    # create the second boundary marker for the logo
  } else {
    # If the logo file cannot be found, we send a 1x1px empty logo image instead
    $logo_img = $empty_img;
    $logo_type = "gif";
    verb("main: Could not find inline logo file at $logofile, setting empty logo image.");
  }

  create_boundary();
  create_message_html();
  $mail{'content-type'} = qq(multipart/related; boundary="$boundary");
  $boundary = '--' . $boundary;

  # Here we define the mail content to be send
  my $mail_content = "This is a multi-part message in MIME format.\n"
  # create the first boundary start marker for the main message
          . "$boundary\n"
          . "Content-Type: text/html; charset=utf-8\n"
          . "Content-Transfer-Encoding: 8bit\n\n"
          . "$html_msg\n";

  # create the second boundary marker for the logo image
  $mail_content = $mail_content . "$boundary\n"
          . "Content-Type: image/$logo_type; name=\"logo.$logo_type\"\n"
          . "Content-Transfer-Encoding: base64\n"
          . "Content-ID: <$logo_id>\n"
          . "Content-Disposition: inline; filename=\"logo.$logo_type\"\n\n"
          . "$logo_img\n";

  # if we got the graph format and a image has been generated, we add it here
  if (defined($graph_img) && $o_format eq "graph") {

    # create the third boundary marker for the graph link image (only if link_id is defined)
    if (defined($link_id)) {
        $mail_content = $mail_content . "$boundary\n"
              . "Content-Type: image/$link_type; name=\"logo.$link_type\"\n"
              . "Content-Transfer-Encoding: base64\n"
              . "Content-ID: <$link_id>\n"
              . "Content-Disposition: inline; filename=\"link.$link_type\"\n\n"
              . "$link_img\n";
    }

  # create the fourth boundary marker for the graph image
    $mail_content = $mail_content . "$boundary\n"
          . "Content-Type: image/$graph_type; name=\"graph.$graph_type\"\n"
          . "Content-Transfer-Encoding: base64\n"
          . "Content-ID: <$graph_id>\n"
          . "Content-Disposition: inline; filename=\"graph.$graph_type\"\n\n"
          . "$graph_img\n";
   }
   # create the final end boundary marker
   $mail_content = $mail_content . $boundary . "--\n";
   # put the completed message body into the mail
   $mail{body} = $mail_content ;
}
elsif ($o_format eq "html") {
  create_message_html();
  $mail{'content-type'} = qq(text/html; charset="utf-8");
  $mail{body} = $html_msg ;
} else {
  create_message_text();
  $mail{'content-type'} = qq(text/plain; charset="utf-8");
  $mail{body} = $text_msg ;
}

sendmail(%mail) or die $Mail::Sendmail::error;
verb("Sendmail Log says:\n$Mail::Sendmail::log\n");
exit 0;

# #######################################################################
# Create a debugging table to check on Nagios and script variables
# Added by Robert Becht to create a HTML table for debugging
# #######################################################################

sub create_debugtable {
  my $varcount = 0;

  # Check if the following variables are defined
  my %param_vars = (
		'script'  => {	"title"			=>  'Script debug data',
				"o_verb"          	=>  \$o_verb,
				"o_version"       	=>  \$o_version,
				"o_help"          	=>  \$o_help,
				"o_smtphost"      	=>  \$o_smtphost,
				"o_customer"      	=>  \$o_customer,
				"o_to_recipients" 	=>  \$o_to_recipients,
				"o_to_group"      	=>  \$o_to_group,
				"o_cc_recipients" 	=>  \$o_cc_recipients,
				"o_bcc_recipients"	=>  \$o_bcc_recipients,
				"o_format"	 	=>  \$o_format,
				"o_addurl"	 	=>  \$o_addurl,
				"o_test"		=>  \$o_test,
				"o_smtphost"	 	=>  \$o_smtphost,
				"domain"		=>  \$domain,
				"logo file"		=>  \$logofile,
				"logo format"		=>  \$logo_type,
				"temporary file"	=>  \$tmpfile,
				"boundary"		=>  \$boundary },
		'nagios'  => {	"title"		   	=>  'Nagios debug data',
				"o_notificationtype"	=>  \$o_notificationtype,
				"o_notificationauth"	=>  \$o_notificationauth,
				"o_notificationcmt" 	=>  \$o_notificationcmt,
				"o_servicedesc"     	=>  \$o_servicedesc,
				"o_servicestate"    	=>  \$o_servicestate,
				"o_servicegroup"    	=>  \$o_servicegroup,
				"o_hostname"        	=>  \$o_hostname,
				"o_hostalias"       	=>  \$o_hostalias,
				"o_hostgroup"       	=>  \$o_hostgroup,
				"o_hostaddress"     	=>  \$o_hostaddress,
				"o_serviceoutput"   	=>  \$o_serviceoutput,
				"o_datetime"        	=>  \$o_datetime,
				"o_to_recipients"   	=>  \$o_to_recipients,
				"o_hostfunction"   	=>  \$o_hostfunction,
				"o_to_group"        	=>  \$o_to_group },
             'nagiosgraph' => { "title"                 =>  'Nagiosgraph debug data',
                                "access URL"            =>  \$ngraph_cgiurl,
                                "rrd_basedir"           =>  \$rrd_basedir,
                                "graph_img_size"        =>  \$graph_img_size,
                                "graph_bgcolor"         =>  \$graph_bgcolor,
                                "graph_type"            =>  \$graph_type }  );

  # loop to display the script variable tables (sorted for stable output)
  foreach $tbl (sort keys %param_vars) {
    $debugtables .= "<table role=\"presentation\" class=\"card\" width=\"$table_size\" cellpadding=\"0\" "
                 . "cellspacing=\"0\" border=\"0\" style=\"width:${table_size}px; max-width:${table_size}px; "
                 . "margin-top:8px; background-color:$c_card_bg; border:1px solid $c_border; border-radius:6px; "
                 . "border-collapse:separate; border-spacing:0; overflow:hidden; text-align:left;\">\n"
                 . "<tr><td colspan=\"2\" style=\"$font background-color:$c_debug_hdr; color:#FFFFFF; "
                 . "padding:4px 10px; font-size:11px; font-weight:bold; letter-spacing:0.5px; "
                 . "text-transform:uppercase;\">" . html_escape($param_vars{$tbl}->{'title'}) . "</td></tr>\n";

    $varcount = 0;
    # Data loop
    foreach $var (sort keys %{$param_vars{$tbl}}) {
      next if ($var eq 'title');
      my $val = ${$param_vars{$tbl}->{$var}};
      $val = (defined($val) && $val ne '')
           ? "<span style=\"$font_mono font-size:12px;\">" . html_escape($val) . "</span>"
           : "<span style=\"color:$c_muted;\">&ndash;</span>";
      $debugtables .= html_row(html_escape($var), $val, $varcount++);
    }
    $debugtables .= "</table>\n";
  }
}
# ##################### End of nagios_send_service_mail.pl ####################
