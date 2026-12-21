# iSlotIt™

SlotIt is now iSlotIt, part of the iBuiltIt family of apps.

iSlotIt is a free appointment book for people who work for themselves and see
clients. Keep your schedule, attendance, and session notes together on your Mac,
with an iPhone companion for when you’re away from your desk.

## Why I built it

I built iSlotIt for my personal trainer. When I got back from vacation,
neither of us could remember whether I’d shown up for the last session
we’d scheduled before I left.

I wanted to make it easy for him to mark attendance and look it up later.
He keeps my workout plans in Google Docs, so I added a way for him to open
them right from my appointment.

I figured other people with a practice might find it handy too. Some clients
come every week, some come every so often, and others book whenever they
need you. I wanted iSlotIt to work whichever way people book.

## What you can do

- Book a one-off appointment or set up a regular time. Move or skip a single
  visit when plans change.
- Record who came, who missed a visit, and what you want to remember next time.
- Look up a client’s past visits or open a saved link, such as a workout plan,
  from the appointment.
- Book a group and record who actually came, including anyone who dropped in.
- If you sell prepaid sessions, see how many a client has left and which visits
  still need payment.
- Keep a local copy on each device and save a backup on your Mac or iPhone.

iSlotIt requires iCloud, even if you use just one device. Use one Apple
Account for iSlotIt on each device and the same account on both. You need
an internet connection to set up or recover your practice. You can work
offline as long as iSlotIt can confirm your Apple Account. Your changes
sync when you reconnect.

![iSlotIt on Mac showing an example client’s visit history](manual/mac/images/client-history.png)

## Availability and Help

I’m testing iSlotIt privately through TestFlight. The current beta is still
listed as SlotIt. You can build iSlotIt from source to try it with sample data.

Both apps include Help you can read offline. On Mac, choose **Help → iSlotIt
Help**. On iPhone, go to **Menu → Settings → Help**. You can also read the
[Mac manual](manual/mac/index.md) or the [iPhone manual](manual/ios/index.md)
here. Each starts with setting up iSlotIt and booking your first visit.

## Build and deploy

You’ll need a Mac with Xcode and Python 3. Open `iSlotIt.xcodeproj` in Xcode.
The **iSlotIt** scheme builds the Mac app (macOS 14 or later). The
**iSlotIt iPhone** scheme builds the iPhone app (iOS 17 or later). The build
guide shows how to run a [local Mac build](docs/building.md#isolated-mac-walkthroughs)
or try the app in the [iPhone Simulator](docs/building.md#islotit-for-iphone).

The build guide also covers [installing signed test builds](docs/building.md#try-the-shared-test-workspace),
[distributing through TestFlight](docs/building.md#testflight-updates), and
[notarizing a Mac download](docs/building.md#notarize-a-mac-distribution-build).

## License

iSlotIt is released under the [Unlicense](LICENSE). Third-party software keeps
its own licenses, listed in **About iSlotIt**.

Stefan Wessels
swessels@email.com
