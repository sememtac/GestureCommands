# Gesture Commands

## 1.3.1

- While you hold a gesture, its button shows the cooldown of the action that will cast as well as its icon -
  the Hold action's, then the Long hold action's - so you can see whether it's ready. Then the button's own
  again when you let go.

## 1.3.0

- Changing a gesture's Tap puts the new one on the crossbar buttons the gesture is bound to, so it stays
  there - no need to Bind it again. (A bound button showing something else, like another spec's bars, is
  left alone.)
- Fixed: moving a gesture's button with the crossbar's edit mode took the gesture off it (the button became
  a plain spell). Swapping two gestures' buttons - in edit mode or with the mouse - now keeps both, and a
  gesture on a macro that shows its spell keeps its button when moved too.
- Fixed (dual spec): rearranging your other talent spec's crossbar, or binding a gesture there, took the
  first spec's gestures off their buttons. Each spec's bars now keep their own gestures, even on the same
  buttons.
- `/gestures test` counts each gesture's buttons on every page (not just the one shown), points out any
  showing something else right now - another spec's bars, or a gesture to Bind again - and lists the last
  times a gesture was taken off a button, and why.
- Fixed: the Hold and Long hold boxes' tooltips said "about 0.5 s" and "about 1.4 s" whatever lengths you
  set; they show your lengths now.
- Fixed: Bind with something on your cursor could put that on the crossbar instead; it now leaves the
  button and your cursor alone and says why. Binding over another gesture's button always takes that
  gesture off it.
- Changing a gesture's Tap leaves your own macros alone: a bound button holding a macro that shows the old
  Tap keeps the macro (Bind again to put the new Tap there).
- Works alongside Blizzard's Press and Hold Casting: buttons without a gesture keep it, a gesture's button
  keeps its own tap and hold (this was already so; now it's tested).
- Fixed: with Press and Hold Casting on, a crossbar button still held when you pressed Bind could keep
  casting after you let go of it (Bind took its release). Bind now takes only the press it binds with.

## 1.2.0

- No more limit of 10 gestures. The list scrolls once it's longer than the window: with the mouse wheel or
  its scroll bar, and with a controller like the game's own lists - the right stick scrolls it, and the
  D-pad scrolls along as you move through it.
- The Hold and Long hold lengths are sliders now (Blizzard's, with < > arrows for the controller), shown in
  seconds. They still go in steps of about 0.2 s - the finest the game lets combat-safe addon code time - but
  go further: the hold up to 2 s, the long hold up to 4 s.
- While you hold a gesture, its button shows the icon of the action that will cast when you let go - the
  Hold action's, then the Long hold action's - and its own icon again once you do.
- "Release for ..." shows the action's icon after its name.

## 1.1.0

- A gesture is on the crossbar buttons you bind it to (Bind, or dragging it from the list). The same spell,
  item or macro put on another button some other way - the spellbook, your bags, the game's bind screen - is
  just that: its own icon, cast on press, no hold. Before, every button holding the Tap was the gesture.
- Two gestures can share a Tap on different buttons.
- Moving a bound button's action to another slot takes the gesture with it; putting something else on it
  unbinds it.
- The picker's Spells list also has profession skills (Fishing, Cooking, First Aid, Find Herbs...), which
  are in the Professions book rather than the spellbook.
- The picker's Items list also has equippable items - a fishing pole, a weapon to swap to - and the
  weapons in your hands. Using one equips it. And quest items that begin a quest, alongside quest items
  with a Use effect, which were already there.
- Updating keeps your setup: gestures stay on every button that holds their Tap now. To make one of those a
  plain spell, put something else on it, then put the spell back.

## 1.0.1

- The Tap can be any spell, item, toy, mount or macro. Before, it had to be a spell, an item, or a macro
  that shows one.
- Fixed: pressing another crossbar button while holding a gesture cancelled the gesture.
- Fixed: with `/gestures padnav own`, the D-pad and A / B / X stayed with the window in combat.
- Fixed: the window's and the picker's close buttons didn't work in combat.
- Fixed: Bind with a mouse click also cast the slot's action; a bind that didn't take said "placed";
  cancelling a bind in combat did nothing.
- Fixed: after a reload in combat, holds didn't work until the next reload.
- Fixed: OK in Name & icon kept the Tap's name even after the Tap changed.
- Fixed: the picker could save to another gesture if you selected or deleted one while it was open.
- New gesture is off at 10 gestures, the most the list shows.
- Picker, with the D-pad: left and right stay in a row (tabs, grid rows, pager, buttons); up and down move
  between them. Before, right from a tab could drop into the grid.
- Secure code the game would refuse is reported at load and by `/gestures test`.

## 1.0.0

Initial release.

- Tap, hold and long-hold gestures for gamepad crossbar buttons. Actions fire on release, with rumble and
  an on-screen prompt at each stage.
- Tap takes a spell, item or macro. Hold and Long hold also take toys and mounts.
- Setup window with full controller support through the game's controller navigation.
- One-step binding to any crossbar button, on any bar and page.
- Custom gesture name and icon, shown on the crossbar button.
- Open from the main menu dial, minimap button, addon compartment, key binding, Options > AddOns, or
  `/gestures`.
- Switch from Totem Commands: recreates its totem gesture and disables it.
- Commands: `/gestures on`, `off`, `test`, `hold`, `hold2`, `minimap`, `debug`, `padnav`.
