<!-- Copyright 2020-2026 Samson (https://github.com/georgio-sd). SPDX-License-Identifier: LicenseRef-PolyForm-Shield-1.0.0 (see LICENSE) -->
# Calendars and contacts

> **Beta.** The calendar is in beta testing. A lot of work went into improving and testing the calendar software:
> errors and wrong behavior were fixed, including in the programs on phones. Please report any calendar error you
> find, with the steps that reproduce it (see [Reporting an error](#reporting-an-error)).

Every mailbox of a Flashlight server has a calendar. People of one mail domain invite each other to meetings,
see when the others are busy, show their calendars to colleagues and let an assistant manage them. People
outside (Gmail, Outlook and others) take part by e-mail, as with any mail server. The "Colleagues" address book
lists everyone of the domain, with their phone numbers.

The calendar works in the webmail at once: the **Calendar** button at the left. On phones and computers it takes
a one-time setup: see [Part 3](#part-3-phones-and-computers).

This guide starts with what people do, step by step ([Part 1](#part-1-what-you-can-do)). The steps are those of
the webmail; where a phone works differently, it says so. The administrator's part is at the end
([Part 5](#part-5-for-the-administrator)).

**Contents**

- [Part 1. What you can do](#part-1-what-you-can-do)
  1. [A reminder for yourself](#1-a-reminder-for-yourself)
  2. [A meeting with colleagues](#2-a-meeting-with-colleagues)
  3. [A meeting with a whole group](#3-a-meeting-with-a-whole-group)
  4. [A meeting with people outside](#4-a-meeting-with-people-outside)
  5. [An invitation from someone outside](#5-an-invitation-from-someone-outside)
  6. [Showing your calendar to a colleague](#6-showing-your-calendar-to-a-colleague)
  7. [An assistant manages a manager's calendar](#7-an-assistant-manages-a-managers-calendar)
  8. [Private and confidential events](#8-private-and-confidential-events)
  9. [Several calendars on the screen](#9-several-calendars-on-the-screen)
  10. [A colleague's busy times](#10-a-colleagues-busy-times)
- [Part 2. The address book: colleagues and groups](#part-2-the-address-book-colleagues-and-groups)
- [Part 3. Phones and computers](#part-3-phones-and-computers)
- [Part 4. Reference](#part-4-reference)
- [Part 5. For the administrator](#part-5-for-the-administrator)

## Part 1. What you can do

### 1. A reminder for yourself

**What it gives:** an event in your calendar that reminds you of itself, on the screen of the webmail and on your
phone.

**How it works:** the reminder is part of the event. A phone shows its own notification at the time. The webmail
shows a pop-up window while it is open in a browser; it has no reminders by e-mail.

**Steps:**

1. In the calendar, double-click the day and time (or click **Create**).
2. Enter the summary. Under **Reminder**, choose when, for example 15 minutes before, and click the **+** next to
   it for a second reminder if you want one.
3. Click **Save**.

### 2. A meeting with colleagues

**What it gives:** your colleagues find the meeting in their calendars at once, answer it there, and you see their
answers.

**How it works:** the server puts the meeting into the calendar of each invited colleague, waiting for the answer,
and brings the answers back into your meeting. The webmail also sends each of them an invitation letter.

**Steps:**

1. Click **Create**, enter the summary, date and time.
2. Open the **Participants** tab. Type a colleague's name or address: the webmail suggests people of the
   "Colleagues" address book. Click **Add participant**. Repeat for everyone.
3. To find a time when everyone is free, click **Find availability...**: it shows everyone's busy times, and
   **Next Slot** and **Previous Slot** move the meeting to the next time all are free.
4. Click **Save**.

How a meeting looks in the calendars:

| Look | Meaning |
|---|---|
| pale, dashed frame, italic title | waiting for your answer |
| hatched | you answered "maybe" |
| pale, struck through | you declined |
| grey, struck through | cancelled by the organizer (stays until you delete it) |

**Answering an invitation:** open the meeting in your calendar and click **Accept**, **Maybe** or **Decline**.
The organizer sees your answer next to your name.

**Sending someone in your place:** click **Delegate** and choose the person. The organizer sees at once that you
delegated the meeting, and gets a letter. The person you chose gets an invitation letter, not the meeting in their
calendar (the server puts into calendars only the organizer's own invitations): when they answer the letter, the
meeting goes into their calendar, and the organizer sees them with their answer.

**A large meeting:** each participant gets a letter of their own, and a user may send 30 letters an hour to people
outside. With more of them, the last letters aren't sent, and the webmail says "Failed to send notifications to event
participants". Letters to colleagues have a limit of their own, 200 an hour, and the meeting is in their calendars
anyway. The administrator can change both ([Limits on outgoing mail](INSTALL.md#limits-on-outgoing-mail)).

**Moving or cancelling:** drag the meeting to the new time, or open it and click **Delete**. The webmail asks
whether to notify the participants. A new time sets everyone's answer back to "waiting": they confirm the new
time.

> On phones the same works in the phone's calendar: invite people, answer invitations, move and delete meetings.

### 3. A meeting with a whole group

**What it gives:** one name invites a whole team, for example "accounting".

**How it works:** a group is a list of people (see [Part 2](#part-2-the-address-book-colleagues-and-groups)). In
the webmail, a group added to a meeting turns into its members, each invited personally.

**Steps:**

1. In **Participants**, type the beginning of the group's name and choose the group from the suggestions (it shows the
   number of its people): it turns into its members at once.
2. Remove anyone who shouldn't come.
3. Click **Save**.

Choose the group from the suggestions, don't type its whole address and add it: then the address itself is invited.
Its members get only a letter, the meeting comes into their calendars when they accept it there, and the group stays
in the list as "waiting".

> Phones and Outlook don't open groups into their members. Invite a group from the webmail.

### 4. A meeting with people outside

**What it gives:** people with any other mail (Gmail, Outlook and others) get your invitation by e-mail and answer
it, and their answers appear in your meeting by themselves.

**How it works:** the invitation goes out as an ordinary invitation letter, which their mail shows with **Yes**,
**No** and **Maybe** buttons. Their answer comes back as a letter, and the server takes it into your meeting when
it arrives. The answer letter also stays in your inbox.

**Steps:**

1. In **Participants**, type the person's full address and click **Add participant**.
2. Click **Save**. Their invitation letter goes out.
3. Their answer appears at their name. The answer of an unusual mail service may not be taken by itself (see
   [Letters with people outside](#letters-with-people-outside)): then open the answer letter and click **Update
   the participant's status**.

Moving or cancelling the meeting sends them a letter too
(see [meeting with colleagues](#2-a-meeting-with-colleagues)).

**If the person doesn't see the meeting,** ask them to look in their spam folder and mark your letter **Not spam**:
Google Calendar takes no notice of a letter that lies there, be it an invitation, a change or an answer. Also, Google
Calendar adds meetings by itself only from people its user already deals with. From anyone else the meeting waits in
the letter until they answer it there with **Yes**, **No** or **Maybe**.

### 5. An invitation from someone outside

**What it gives:** an invitation from a person you know appears in your calendar by itself, waiting for your
answer.

**How it works:** when the invitation letter arrives, the server checks that it really comes from its sender and
that you know them: you wrote to them from the webmail, you have them in your contacts, or you already have a
meeting with them. Then the meeting goes into your calendar (pale: waiting for your answer). Its later changes and
its cancellation change it too. An invitation from a stranger stays only a letter, so nobody can fill your
calendar with spam.

**Steps:**

1. Find the meeting in your calendar (or the invitation letter in your inbox).
2. Answer it: in the calendar (**Accept**, **Maybe**, **Decline**) or in the letter. The organizer gets your answer
   letter.
3. For an invitation from someone you don't know yet: open the letter and click **Accept** (or another answer):
   the meeting goes into your calendar.

### 6. Showing your calendar to a colleague

**What it gives:** a colleague sees your events in their own calendar, on the webmail and on their phone.

**How it works:** you share a calendar with a person, to read it or also to change it. Your private and
confidential events stay closed (see [Part 1, 8](#8-private-and-confidential-events)).

**Steps:**

1. Select your calendar in the list at the left, open **Calendar actions** (the menu above the list) and choose
   **Edit/Share calendar**, then the **Sharing** tab.
2. Type the colleague's address, choose **Read** (or **Write**, to read and change) and add them.
3. Click **Save**.

Your colleague finds your calendar in their list as "Your Name (you@yourdomain)", or "Your Name
(you@yourdomain): Calendar name" for another calendar of yours, switched off at first: they switch it on to see
your events. An iPhone or iPad shows it after its next sync; on Android it is switched on in DAVx⁵ first, and
Outlook needs a profile for it (see [Part 3](#part-3-phones-and-computers)). There the address is short: "Your Name
(you@): Calendar name".

To stop sharing, remove the person in the same tab.

### 7. An assistant manages a manager's calendar

**What it gives:** an assistant plans meetings, moves them and answers invitations for the manager, as Outlook's
delegates do.

**How it works:** the manager shares the calendar with the assistant to **read and change** it. Everything the
assistant does in it is done for the manager:

- a meeting the assistant makes there is the manager's: the manager is its organizer, the invitations come from
  the manager, and the answers come back to the manager's meeting (people's mail programs may show "sent by" the
  assistant);
- the assistant answers the manager's invitations for the manager;
- the assistant sees the manager's confidential events, but not the private ones (see
  [Part 1, 8](#8-private-and-confidential-events)).

A meeting the assistant makes in their own calendar stays the assistant's.

**Steps for the manager:**

1. Share the calendar with the assistant (see [Part 1, 6](#6-showing-your-calendar-to-a-colleague)), choosing
   **Write**.

**Steps for the assistant:**

1. Switch on the manager's calendar in the list ("Manager's Name (address)"). To work in it alone, click its eye
   (see [Part 1, 9](#9-several-calendars-on-the-screen)).
2. Make meetings as usual: check that **Calendar** in the event dialog shows the manager's calendar. In
   **Participants** the organizer is the manager.
3. To answer an invitation of the manager, open it in the manager's calendar and click **Accept**, **Maybe** or
   **Decline**: the answer goes as the manager's.

> In the other programs, choose the manager's calendar for the new meeting: the server makes the manager its
> organizer, as in the webmail.

**What an assistant can do in each program:**

| In the manager's calendar | Webmail | iPhone, iPad | Android (Google Calendar) | Outlook (classic) |
|---|---|---|---|---|
| Make and change events without participants | yes | yes | yes | yes |
| Make a meeting | yes | yes | yes | yes |
| Move a meeting | yes | yes | no | yes, with colleagues only |
| Delete (cancel) a meeting | yes | yes | yes | yes, with colleagues only |
| Answer an invitation for the manager | yes | yes | no | no |

Google Calendar and Outlook take the manager's meetings for someone else's. Outlook therefore sends no letters when
the assistant moves or deletes one: colleagues see the change in their calendars, people outside don't learn of
it. An answer given for the manager in Outlook stays in Outlook. Use the webmail for what the table says "no" to, and
for meetings with people outside.

### 8. Private and confidential events

**What it gives:** events in a calendar you share that others must not read: a doctor's visit, a salary talk.

**How it works:** an event marked **private** or **confidential** shows to the others as **Busy**, with its time
only. The server gives them this copy instead of the event: their programs never receive the details.

| Event | You | Shared to read | Shared to read and change (an assistant) |
|---|---|---|---|
| public | everything | everything | everything, may change it |
| confidential | everything | "Busy", its time only | everything, may change it |
| private | everything | "Busy", its time only | "Busy", its time only; may not change it |

Your busy and free times show to colleagues as always, without any details.

**Steps:**

1. In the event dialog, set **Privacy** to **Private** or **Confidential**.
2. Click **Save**.

Where the mark can be set: in the webmail, and on Android ("Private"). The calendar of iPhone and iPad can't set
it, but keeps a mark set elsewhere.

An assistant who marks an event **private** in the manager's calendar stops seeing it: private means "for the
calendar's owner only".

### 9. Several calendars on the screen

**What it gives:** your own calendar and the calendars shown to you, together or one at a time.

**How it works:** each calendar in the list at the left has two controls.

- The **switch** sets your usual view: the calendars you want to see every day.
- The **eye** is a quick look: it shows only the calendars with an eye on and leaves the switches as they are. It
  can show a switched-off calendar too. Take the eyes off, and your usual view comes back.

The webmail remembers both for your next visit.

**Steps:**

- **Show or hide** a calendar in your usual view: click its switch.
- **Look at one calendar alone:** click its eye. To add one more calendar to the look, Ctrl-click its eye.
- **Back to the usual view:** click the eye again (with several eyes on, Ctrl-click each of them).
- **Choose where a new event goes:** a new event goes to a calendar you see: one with an eye on, or, with no eye
  on, a switched-on one, and one you may add events to. Of those, the webmail fills in the **Calendar** field of
  the event dialog with:
  1. the only one;
  2. else the one selected in the list (click its name);
  3. else your main calendar;
  4. else another calendar of your own;
  5. else the first in the list.

  You can still choose another calendar in that field. If no calendar you see takes new events (say, you look
  with the eye at a calendar shown to you to read only), no event dialog opens: the webmail asks you to show a
  calendar you may add events to.

### 10. A colleague's busy times

**What it gives:** you see when a colleague is busy, on your own calendar, without them showing you their
calendar.

**How it works:** their busy times show as grey **Busy** blocks, without titles or details. Which of their
calendars count is their choice (see **Count in my busy time** in [Who sees what](#who-sees-what)). An all-day event
makes them busy from midnight to midnight by the server's clock. If they work in another time zone, those hours are
off by the difference.

**Steps:**

1. In the search field above the calendar list, type part of the colleague's name or address and press **Enter**.
2. Under **Available Calendars**, switch the colleague on. They join your list as "Name (address)", with a person
   icon, and stay there for your next visits.
3. Their busy times show on the grid. The eye works as with any calendar: a look without switching them on.

**To take a colleague off the list:** click their name, then the menu above the list (⋮) → **Remove from list**.

This is in the webmail. On iPhone, iPad and Mac the colleagues' busy times show when you invite them.

## Part 2. The address book: colleagues and groups

**Colleagues.** The address book **Colleagues (your domain)** lists everyone with a mailbox in your mail domain,
with their names. It is up to date by itself: a new mailbox appears in it, a removed one goes. It is read-only.
In the webmail it suggests people when you type an address, in letters and in meetings. Phones get it too (see
[Part 3](#part-3-phones-and-computers)): Android's calendar suggests attendees only from the phone's contacts.

The names come from the mailboxes the administrator made. Your own name in the webmail's settings
(**Settings → Identities**) only signs your letters.

**Your phone numbers.** Add your mobile and work phone in the webmail: **Settings → Preferences → Phone
numbers**. Your colleagues then see them in the Colleagues address book, in the webmail and on their phones.
However you type a number, it is saved in one form: `212.555.0123` becomes `(212) 555-0123`. A work extension goes
after the number with `ext` or `x`: `(212) 555-0123 ext 205`; an internal number alone (2-6 digits) works too. A
number of another country needs `+` and its country code. To remove a number, empty its field and save.

**Groups of the company.** A group is one address for several people, for example `accounting@yourdomain`. Mail
to it goes to everyone in it, and in the webmail it is a group of the Colleagues address book: in a letter or a
meeting it turns into its members. Groups are made by the administrator: ask them for one (see
[Part 5](#making-a-group-of-the-company)).

**Your own groups.** Each person can also make groups of their own, for the people they often write to:

1. Open **Contacts**, then **Personal Addresses**.
2. In the menu of the address book (the three dots, or **More**), choose **Add group** and name it.
3. Select people in the list and drag them onto the group (or use **More → Assign to group**). People not in your
   contacts yet: add them first with **Create**.

In a letter or a meeting, type the group's name and choose it: it turns into its members.

> Phones get the people of the Colleagues address book, not its groups. A new colleague, a new number or a colleague
> who left shows there after the phone's next sync of the contacts: on iPhone and iPad when you open **Contacts**, on
> Android every 4 hours, or at once with **Synchronize now** on the **CardDAV** tab of DAVx⁵.

## Part 3. Phones and computers

Calendars and contacts come to phones and computers through two standard services: **CalDAV** (calendars) and
**CardDAV** (contacts). Set them up once per device, with the mailbox's address and password. The mail itself is
set up apart: see [Mail programs](INSTALL.md#mail-programs).

Most programs find the server by the address alone. If one asks for a server, enter
`https://mail.<main domain>/dav/` (your administrator tells you the main domain: the server's name is the same
for every domain of the server).

### Android

Android has no CalDAV of its own: install **DAVx⁵** (free from F-Droid, paid in Google Play). It brings the
calendars into the phone's calendar app and the Colleagues address book into its contacts.

1. In DAVx⁵, tap **+**, choose **Login with email address** and enter the address and the password. (If it doesn't
   find the server: **Login with URL and user name**, with the URL above.)
2. Keep the account name it offers: **your e-mail address** (Android uses it as you, the organizer of your
   meetings).
3. For **Contact group method** keep the default ("Groups are separate vCards"). Skip the offer of a tasks app.
4. On the **CalDAV** tab, switch on the calendars to have on the phone; on the **CardDAV** tab, switch on
   **Colleagues**.
5. In DAVx⁵'s settings, set the sync of calendars to every 15 minutes, and in Android's battery settings let DAVx⁵
   run **Unrestricted**.
6. In **Google Calendar** (if that is your calendar app): **Settings** → **Manage accounts** → under **Non-Google
   accounts**, switch on your account. Until then Google Calendar doesn't show the calendars of DAVx⁵.

**A calendar shown to you later:** in DAVx⁵, open your account, tap **Refresh list** on the **CalDAV** tab, switch
the calendar on and tap **Synchronize now**. Tap **Refresh list** also when you were given the right to change a
calendar (or it was taken away): until then the phone keeps the old right.

Your changes reach the server within a minute or two; changes of others reach the phone at the next sync (every
15 minutes at most often: an Android limit). **Refresh** in the calendar app syncs at once.

### iPhone and iPad

Calendars and contacts are two accounts, each with server `mail.<main domain>`, user name your e-mail address and
your password:

1. **Calendars:** Settings → Apps → Calendar → Calendar Accounts → Add Account → Other → **Add CalDAV Account**.
   After **Next** comes a screen with **Calendars** and **Reminders**: keep **Calendars** on and tap **Save**. (An
   account saved without that screen shows "Inactive" and doesn't sync: delete it and add it again.)
2. **Contacts:** Settings → Apps → Contacts → Contacts Accounts → Add Account → **Add Other Account…** (at the
   bottom of the list) → **CardDAV Account**. After **Next**, the phone asks about the contacts already on it:
   **Keep on My iPhone** (or iPad). The Colleagues address book appears in Contacts.

Your changes reach the server at once; changes of others reach the phone at its next sync. Opening Calendar
doesn't always sync: to sync at once, tap **Calendars** at the bottom and pull the list down.

To answer one meeting of a repeating series, open that day's meeting, answer, and choose **Save for This Event
Only**: the organizer sees your answer for that day only.

The default calendar for new events is in Settings → Apps → Calendar → **Default Calendar**.

### Thunderbird

1. **Calendars:** in the Calendar, **New Calendar → On the Network**; user name your e-mail address, location
   `https://mail.<main domain>/dav/`. Thunderbird lists your calendars and those shown to you: choose them.
2. **Contacts:** in the Address Book, **New Address Book → Add CardDAV Address Book**, with the same address.

### Mac

System Settings → **Internet Accounts** → Add Account → Add Other Account → **CalDAV account**, then again for a
**CardDAV account**. Account type **Automatic**, with your e-mail address and password (or **Manual**, with the
server `mail.<main domain>`).

### Outlook for Windows

The desktop Outlook of Microsoft Office or Microsoft 365 for Windows ("Outlook (classic)" in the Start menu;
Outlook 2013 to 2021 and Microsoft 365) takes calendars and contacts through a free add-in, **CalDav
Synchronizer**. The new Outlook for Windows, Outlook on the web, Outlook for Mac and the Outlook phone apps can't
take it: use the webmail, or the calendars and contacts of the system (see above).

1. **The mailbox.** File → **Add Account**, with the e-mail address and the password. For an address of the
   server's main domain Outlook finds the server by itself; for another domain of the server choose **Advanced
   options → Let me set up my account manually → IMAP** and enter the server `mail.<main domain>` (see
   [Mail programs](INSTALL.md#mail-programs)).
2. **The add-in.** Close Outlook. Download CalDav Synchronizer
   (https://github.com/aluxnimm/outlookcaldavsynchronizer/releases), unpack it and start **setup.exe**. Outlook
   gets a **CalDav Synchronizer** tab.
3. **The calendar.** On that tab: **Synchronization Profiles** → **+** → **Generic CalDAV/CardDAV**, then:
   - **Outlook folder:** the calendar of your mailbox ("Calendar (This computer only)");
   - **Synchronize items immediately after change:** off (see below);
   - **DAV URL** `https://mail.<main domain>/dav/`, **Username** and **Email address** your e-mail address,
     **Use IMAP/POP3 account password** on;
   - **Show Advanced Settings:** **Use WebDAV collection sync** on, **Synchronization interval** 5 minutes;
   - **Conflict resolution:** **Outlook wins**. When a meeting changes in Outlook and on the server between two
     syncs (you answer while a colleague answers too), the add-in otherwise keeps the newer version and your
     answer can be lost. The server takes only your own part from Outlook anyway: the meeting stays as the
     organizer made it;
   - **Test or discover settings**, and choose your calendar;
   - **Event Mapping Configuration** (under the profile on the left): **Use GlobalAppointmentID for UID
     attribute** on; keep **Set SCHEDULE-AGENT=CLIENT** on (the default).
4. **Colleagues.** In Outlook's contacts, make a folder for them (right-click **Contacts** → **New Folder**), and a
   second profile for it: the same server settings, but **Use WebDAV collection sync** off, choose **Colleagues**,
   and **Synchronization mode: Outlook ← Server (Replicate)** (the book can only be read).

A calendar shown to you is one more profile, with a calendar folder of its own (**Add multiple profiles**, the
second button in the profiles window, makes the profiles of all your calendars at once):

- **Shown to you to read only:** set the profile's **Synchronization mode** to **Outlook ← Server (Replicate)**. Then
  a change made in Outlook by mistake is undone at the next sync. Otherwise it stays in Outlook, though the server
  refused it.
- **Now you may change it, too:** set the mode of the same profile back to **Outlook ←→ Server (Two-Way)**. Don't make
  a new profile for the same folder: it would put the folder's old "Busy" entries on the server as new events.
- **A private event of the owner ("Busy"):** the server refuses a change of it, but Outlook keeps showing yours.
- **No longer shown to you:** its profile fails to sync, delete it.

What to know:

- **Meetings.** Outlook sends the letters of what you do in it itself: invitations, changes, cancellations and
  answers. People outside get one letter, from Outlook. When you move, cancel or answer the same meeting on your
  phone or in the webmail, the letter goes from there. Colleagues get Outlook's letters too, and the server puts the meeting
  into their calendars at once, as for meetings of the webmail. An invitation from a colleague is one meeting in
  Outlook, and your answer reaches the organizer's meeting at the next sync.
- **A changed meeting.** When you move a meeting, Outlook asks whether to send an update: choose it, and press
  **Send Update** in the meeting that opens. Keep "Synchronize items immediately after change" off: with it on,
  the add-in rewrites the meeting while Outlook prepares the letter, and no letter goes out. The change reaches the
  server at the next sync.
- **Answers.** Outlook's **Tracking** shows an answer once Outlook has read the answer letter in the Inbox (the
  server sends one for answers given on phones too; **Send/Receive** fetches the letters at once); the webmail and
  phones show it at once.
- **A colleague's meeting moved.** Your answer goes back to "waiting" on the server, and the organizer sees that.
  If the add-in brings the new time before Outlook reads the letter about it, Outlook still shows your old answer
  at the new time: answer again from the letter ("... has been updated") in the Inbox.
- **A colleague's meeting cancelled.** Outlook marks it "Canceled:"; remove it from the calendar yourself, as
  Outlook asks.
- **A meeting twice.** When Outlook makes a second copy of a meeting from the invitation letter, the server takes
  your answer from it, and the add-in removes that copy at the next sync.
- **Busy times.** Outlook doesn't show colleagues' busy times from the server: use the webmail.

### What works where

| | Webmail | Android | iPhone, iPad | Thunderbird, Mac | Outlook (classic) |
|---|---|---|---|---|---|
| Events, reminders | yes | yes | yes | yes | yes |
| Invite colleagues and people outside | yes | yes | yes | yes | yes |
| Answer invitations | yes | yes | yes | yes | yes |
| Calendars shown to you | yes | yes | yes | yes | yes (a profile each) |
| Share your calendar with colleagues | yes | no | no | no | no |
| Mark an event private or confidential | yes | private only | no (keeps the mark) | depends on the program | yes (Private; Confidential in Properties) |
| Groups as participants | yes | no | no | no | no |
| Colleagues address book | yes | yes (people) | yes (people) | yes (people) | yes (people) |
| Suggest colleagues as attendees | yes | from the contacts | yes | from the contacts | from the contacts |
| A colleague's busy times on the grid | yes | no | no | no | no |
| Set a calendar's "Count in my busy time" | yes | no | no | no | no |
| Enter your phone numbers | yes | no | no | no | no |
| See colleagues' phone numbers | yes | yes | yes | yes | yes |

## Part 4. Reference

### Who sees what

| | The owner | Shared to read | Shared to read and change |
|---|---|---|---|
| Public events | see, change | see | see, change |
| Confidential events | see, change | "Busy" | see, change |
| Private events | see, change | "Busy" | "Busy" |
| Share the calendar with colleagues | yes | no | no |
| Meetings made in the calendar | the owner's | — | the owner's, sent by the changer |

Everyone of the domain sees everyone's busy and free times, without titles: in **Find availability...**, on the
grid (see [A colleague's busy times](#10-a-colleagues-busy-times)) and on Apple devices.

**Count in my busy time.** Each of your calendars has this switch, in its properties (on by default, for
calendars made on a phone too): your busy times come from the calendars that have it on. Switch it off for a
calendar that isn't your time, for example the team's vacations or birthdays. A single event can be marked free as
well (**Show me as**).

### Letters with people outside

| What happens | Letter | Into the calendar by itself |
|---|---|---|
| You invite, change or cancel a meeting | goes to them | — |
| They answer your invitation | comes to you | yes, if genuine (see below) |
| They invite you, change or cancel their meeting | comes to you | yes, if genuine and you know them |
| You answer their invitation | goes to them | — |

**Genuine:** the letter came from outside, and the mail service of its sender vouched for it (DKIM or DMARC: Gmail,
Outlook.com, Microsoft 365, iCloud, Yahoo and most company mail do). A letter that isn't, stays a letter: use its
buttons (**Update the participant's status**, **Accept** and others).

**You know them:** you wrote to them from the webmail, or they are in your contacts, or you already have a meeting
with them. Letters you send from a phone or another mail program don't count: add the person to your contacts.

A change or cancellation of one occurrence of a repeating meeting stays a letter too.

**In their spam folder:** a letter of yours that the other mail service took for spam doesn't reach the person's
calendar (see [A meeting with people outside](#4-a-meeting-with-people-outside)). The same holds for your answer: the
organizer goes on seeing you as not answered until they mark the letter **Not spam**.

The administrator can switch both off (see [Part 5](#switching-letters-into-the-calendar-off)).

### Programs: what to know

- **A new service on an Android phone.** DAVx⁵ looks at what the server offers only when its account is made: an
  account made before the server had contacts has only calendars. Remove the account in DAVx⁵ and add it again
  (sync it first); nothing is lost on the server.
- **iPad without "Invitees".** An iPad keeps what the server offered when its account was made: an account made
  before meetings existed on the server can't invite. Remove the account and add it again.
- **A changed password.** For up to 10 minutes after a change, the old password still works on a device that used
  it. After that, a phone with the old password fails at every sync: enter the new one on the phone at once.
  Repeated failures make the server stop answering that phone's address for a while (see
  [Part 5](#a-user-cant-sign-in-any-more)).
- **Gmail and new times.** When the organizer moves a meeting, Gmail (as this server) sets the guests' answers back
  to "waiting".
- **"Do not send a response"** in the webmail skips only the letter: a colleague organizer still sees your answer.

### Reporting an error

The calendar is in beta: errors are possible. When something works wrong, write down:

1. what you did, step by step (which program: webmail, Android with DAVx⁵, iPhone and so on);
2. what you expected and what happened;
3. the time it happened, for the administrator's logs.

Give it to your administrator. Administrators report errors of Flashlight at
<https://github.com/georgio-sd/flashlight/issues>.

## Part 5. For the administrator

### Fill in the names of the mailboxes

The Colleagues address book takes each person's name from the **Name** of the mailbox in PostfixAdmin. Without
names it is a list of addresses, and invitations show addresses instead of people. Fill in every mailbox's name
(PostfixAdmin → Virtual List → edit the mailbox).

### The country of phone numbers

Phone numbers typed without `+` and a country code count as US numbers. US numbers are shown in the national
form, `(212) 555-0123`, others in the international one, `+44 7911 123456`. For a server in another country, in
`/mnt/mailserver/etc/roundcube/custom.inc.php`:

```php
$config['directory_phone_region'] = 'GB';   // two letters (ISO 3166): CA, DE, FR ...
```

Numbers already saved stay right (they are kept with their country code); only their look changes.

### Making a group of the company

A group is an alias with several recipients. In PostfixAdmin 4.0.7's English interface aliases are called
"Forwards":

1. PostfixAdmin → **Virtual List** → **Add Forward** (not "Add Alias Domain", which forwards a whole domain).
2. **Forward:** the group's address, for example `accounting`.
3. **To:** the members' addresses, one per line.
4. Save.

The group appears in everyone's Colleagues address book (in the webmail). An alias with a single recipient is a
group too, which can grow later. Role addresses (postmaster, abuse, noreply and the like) and aliases without a
recipient in the domain aren't shown as groups.

### Switching letters into the calendar off

Letters of people outside go into the calendar by themselves
(see [Letters with people outside](#letters-with-people-outside)). The settings are in
`/mnt/mailserver/etc/calendar/custom.ini`, read at every delivery: a change works at once, without a restart, and
upgrades keep the file.

```ini
; invitations of people outside into the calendar: all, known (people the user wrote to
; or has in contacts), no
;invitations_from_outside = known

; answers of people outside into the meeting: yes, no
;answers_from_outside = yes
```

The values after `;` are the defaults. To change one, remove its `;` and set the value, for example
`invitations_from_outside = no`. With `all`, a genuine invitation goes into the calendar even from a stranger.

### Office hours and the first day of the week

The webmail opens the calendar at the office hours (8 to 18) and starts weeks on Monday. For everybody, in
`/mnt/mailserver/etc/roundcube/custom.inc.php`:

```php
$config['calendar_work_start'] = 9;     // office hours, whole hours
$config['calendar_work_end'] = 17;
$config['calendar_first_day'] = 0;      // 0 Sunday, 1 Monday ... 6 Saturday
```

Each person can change their own in the webmail: Settings → Preferences → Calendar.

### Turning the calendar off

In `/mnt/mailserver/etc/roundcube/custom.inc.php`:

```php
$config['plugins'] = array_values(array_diff($config['plugins'], ['calendar']));
```

The webmail no longer shows the calendar. Phones keep working with the server; the calendars stay where they are,
and invitations from outside still go into them.

### A user can't sign in any more

A phone with an old password, or several wrong passwords in a row, gets its address banned by fail2ban (see
[fail2ban](INSTALL.md#fail2ban)): the calendars through the jail `dav-auth`, which bans the web ports (the webmail
too, for that address). The same wrong password repeated by a program counts once in 10 minutes, so a mistyped
password alone rarely bans anyone. Offices belong in fail2ban's `ignoreip`.

```
sudo fail2ban-client status dav-auth
sudo fail2ban-client unban 203.0.113.5
```

Then have the user enter the right password on every device.

### Logs

The calendar server writes its own logs in `/var/www/dav/logs/`:

| Log | What's in it |
|---|---|
| `auth.log` | failed sign-ins of programs and phones (fail2ban reads it) |
| `imip.log` | letters about meetings: sent to people outside, those received and what was done with them, and users' own answers taken into their calendars |
| `meetings.log` | meetings the server changed: answers set back to "waiting" after a new time, the organizer changed for a calendar's owner |
| `errors.log` | PHP errors of the calendar server (made at the first one) |

Errors of the webmail's calendar are in the webmail's log, `/var/www/webmail/logs/errors.log`.
