"""The game: Brick Hammerstrom and the Velvet Nebula.

An original comic sci-fi adventure. Positions: x in bytes (8 pixels,
0..123 for Brick's left edge), y = scene row of Brick's boots
(the scene is 1024x576). See mkdata.py for the rule DSL.
"""
from mkdata import (G, has, hasnt, here, flag, noflag, nearx, chance,
                    present, ctr_is, ctr_gt, worn, notworn, say, get,
                    destroy, place, setf, clrf, setc, decc, incc, goto,
                    points, die, win, puton, face)

G.title = 'Brick Hammerstrom and the Velvet Nebula'
G.start = ('bridge', 14, 470)

v = G.vocab
v('talk', 'speak chat converse ask greet hello hi')
v('flirt', 'wink seduce woo charm compliment smile kiss smooch romance')
v('give', 'offer hand')
v('show', 'present flash')
v('use', 'apply operate')
v('spray', 'squirt spritz')
v('kick', 'hit bang thump whack shake')
v('ring', 'ding')
v('fly', 'launch pilot takeoff depart blastoff engage')
v('open', 'unlock')
v('push', 'press')
v('drink', 'sip quaff taste')
v('throw', 'toss hurl fling lob chuck')
v('say', 'tell answer reply shout yell')
v('buy', 'order purchase')
v('pay',)
v('sit', 'lounge')
v('stamp',)
v('smell', 'sniff')
v('dance',)
v('comb', 'brush fix style')

# ---------------------------------------------------------------------
# rooms

G.room('bridge', 1, 'Bridge of the U.E.S. Fabulous', """
The bridge of the U.E.S. Fabulous: two seats, one of them yours, and
the other one is a cupholder. A vanity mirror ringed with bulbs hangs
on the left wall. P.R.I.M., the ship's computer, regards you from her
screen above the console. A big red button sits on the console with
nothing written on it, which has always felt like a dare. The hatch
is to the right. Through the viewport: the grey impound lot of a
backwater moon.""")

G.room('lot', 2, 'Impound Lot 9', """
Impound Lot 9, under a scratched glass dome on a moon nobody visits on
purpose. Your ship, the Fabulous, squats to the left with a yellow
wheel clamp the size of a hot tub on its landing strut. A boxy droid
on treads guards it. A landing lane runs across the lot, and the
Impound Office is off to the right.""")

G.room('office', 3, 'The Impound Office', """
The Impound Office. It smells of toner and despair. Behind the
counter sits a clerk with three eyes, six arms and a beehive hairdo
that must be load-bearing. On the counter: a bell, a tray of forms
and a rubber stamp. A coffee machine wheezes in the corner, and a
LOST & FOUND bin sits by the door. The exit is to the left.""")

G.room('concourse', 4, 'Halcyon Docking Concourse', """
The docking concourse of Pleasure Station Halcyon. Beyond the great
window the Velvet Nebula glows like a lava lamp left on overnight. A
fountain with a winged robot cherub burbles in the middle of the
floor. An information kiosk smiles at nobody in particular. Berth 44,
where the Fabulous is docked, is to the left; a tailor's shop opens
at the back, and the promenade is to the right.""")

G.room('tailor', 5, 'Stitches & Bolts', """
Stitches & Bolts, bespoke tailoring. Bolts of cloth line the walls,
two mannequins model tuxedos so sharp they could cut glass, and a
three-way mirror waits to tell you three times how good you look. A
robo-tailor with a great many arms hums in the middle of the shop.
The concourse is back the way you came.""")

G.room('promenade', 6, 'The Promenade', """
The Promenade. At the far end, the grand doors of the Velvet Nebula
ballroom stand behind a velvet rope, and in front of the rope stands
a very tall, very snooty doorbot with a bow tie and a monocle.
Posters advertise the gala and the casino. The concourse is back to
the left.""")

G.room('ballroom', 7, 'The Velvet Nebula Ballroom', """
The Velvet Nebula ballroom, all chandeliers and chamber music.
Ambassador Solenne Vey stands on the dais, tall and luminous under a
crested headdress. Beside her looms a gentleman in a cape and a top
hat, with a moustache so magnificent it is almost certainly a lie. A
great bowl of punch sits on a table to the left, and an octopus in a
waistcoat tends the bar on the right.""")

# ---------------------------------------------------------------------
# objects

G.obj('toupee', 'toupee hair wig rug hairpiece quiff', 'a toupee', """
Your toupee: a lustrous, gravity-defying wave of synthetic hair,
lacquered into the shape of a breaking surf. It cost more than the
ship. It is fastened with nothing but confidence.""",
      room='carried', portable=True, wearable=True, worn=True)

G.obj('spray', 'hairspray spray can aerosol lacquer', 'a can of hairspray', """
A can of HOLD-FAST Extreme Hold Hairspray. "Sets in seconds. Holds
for centuries. Do not spray on food, pets, or diplomats." It is very
nearly full.""",
      room='bridge', x=22, y=254, sprite='spray', portable=True)

G.obj('medals', 'medals medal case box', 'a velvet case of medals', """
Your medals, in a velvet case. Each one commemorates a moment of
greatness: Participation (Cadet Swim Meet), Participation (Spelling),
Third Runner-Up (Sector Moustache Contest) and a Participation
medal for participating in a Participation ceremony. They are made of
some heavy, shiny alloy, which is the best thing about them.""",
      room='bridge', x=8, y=266, sprite='medals', portable=True)

G.obj('form', 'form forms paper release', 'a release form', """
Form 9-B, Release of Impounded Vessel. There is a box marked
OFFICIAL STAMP that you are clearly not meant to fill in yourself.""",
      room='office', x=79, y=282, sprite='form', portable=True)

G.obj('coffee', 'coffee cup mug java', 'a cup of impound coffee', """
A cup of coffee from a machine installed in 2291. It is the colour of
a black hole and roughly as dense. A spoon would stand up in it, and
then quietly dissolve.""",
      room=None, x=113, y=296, sprite='coffee', portable=True)

G.obj('invitation', 'invitation invite card', 'a gold-edged invitation', """
Heavy card, gold edges. "Ambassador Solenne Vey requests the pleasure
of the company of CAPTAIN RICK HAMMERSTONE, Hero of the Garnet
Expanse, at the Velvet Nebula Gala, Pleasure Station Halcyon. Formal
dress." The station's coordinates are printed on the back. Rick
Hammerstone. Brick Hammerstrom. It's practically addressed to you.""",
      room=None, portable=True)

G.obj('tux', 'tuxedo tux suit dinner jacket', 'a tuxedo', """
A midnight-black tuxedo with satin lapels, cut to your exact
measurements, including the parts held in by the corset. The tailor
has sewn a tiny lightning bolt into the lining. You didn't ask. You
approve.""",
      room=None, portable=True, wearable=True)

G.obj('stamp', 'stamp', 'a rubber stamp', """
A rubber stamp reading APPROVED. It is chained to the counter, which
says a lot about the clientele.""", room='office')

R = G.rule

# ---------------------------------------------------------------------
# everywhere

R('*', 'TURN', [has('spray')], [points('spray', 5)])
R('*', 'wear tux', [has('tux'), notworn('tux')],
  [puton('tux'), points('tux_on', 5), say("""
You slip into the tuxedo. In the nearest reflective surface, a
legend straightens his bow tie. You'd ask him for an autograph, but
he's busy being you.""")])
R('*', 'remove toupee', [has('toupee')], [say("""
Remove the toupee? In public? There are things a captain simply does
not do.""")])
R('*', 'comb toupee', [], [say("""
You give the toupee a loving pat. It springs back into shape like a
loyal dog.""")])
R('*', 'comb', [], [say("""
You give the toupee a loving pat. It springs back into shape like a
loyal dog.""")])
R('*', 'smell', [], [say("You smell faintly of hairspray and destiny.")])
R('*', 'dance', [], [say("""
You bust out the Hammerstrom Hustle, a dance you invented and which
has been banned on four worlds. Nobody is watching. Their loss.""")])
R('*', 'flirt', [], [say("Flirt with whom? Narrow it down, Romeo.")])
R('*', 'flirt toupee', [], [say("""
You wink at your toupee. It is the most stable relationship you have
ever had.""")])
R('*', 'flirt *', [], [say("""
You flash your most dazzling smile. It reflects off everything shiny
in the area and accomplishes nothing.""")])
R('*', 'talk', [], [say("You make a stirring speech to no one in particular. You're very moved.")])
R('*', 'talk *', [], [say("They don't seem interested in a conversation with you. Their loss.")])
R('*', 'give *', [], [say("They don't want that. Their loss, again.")])
R('*', 'show *', [], [say("Nobody here is impressed. You're used to it, though you'd never admit it.")])
R('*', 'throw *', [], [say("You'd better hang on to that.")])
R('*', 'drink *', [], [say("You're not thirsty enough for that.")])
R('*', 'spray toupee', [has('spray')], [say("""
You give the toupee another coat. It could now survive re-entry.""")])
R('*', 'spray *', [hasnt('spray')], [say("You don't have anything to spray with.")])
R('*', 'use spray toupee', [has('spray')], [say("""
You give the toupee another coat. It could now survive re-entry.""")])
R('*', 'spray', [has('spray')], [say("""
You spray a little into the air and breathe deeply. Ahh. The smell
of victory, or possibly of propellant.""")])
R('*', 'say', [], [say("You say something witty. It's wasted on this crowd.")])
R('*', 'say *', [], [say("Nobody responds. Tough room.")])
R('*', 'buy *', [], [say("With what? You have three credits and a coupon for half off a hair transplant.")])
R('*', 'pay *', [], [say("With what? You have three credits and a coupon for half off a hair transplant.")])
R('*', 'sit', [], [say("There's nowhere suitably heroic to sit.")])
R('*', 'fly', [], [say("You'd need to be aboard the Fabulous for that, Captain.")])

# ---------------------------------------------------------------------
# the bridge

R('bridge', 'ENTER', [noflag('intro')], [setf('intro'), say("""
Captain's log, supplemental: Captain Brick Hammerstrom here, hero,
legend and the finest-looking officer in the Unified Earth Survey
Service. My ship, the Fabulous, and I have stopped on this moon for
a brief rest. A brief, unscheduled, apparently illegal rest.|
(Type HELP for help. Walk with the arrow keys, or with 8 4 6 2 when
the command line is empty.)""")])
R('bridge', 'ENTER', [flag('flown'), noflag('seen_dock')], [setf('seen_dock'), say("""
P.R.I.M.: "We are docked at Pleasure Station Halcyon, berth 44. I
have parked us in the only space available. I am sure it's fine.\"""")])

R('bridge', 'look mirror', [], [say("""
You check yourself out. The jaw: chiselled. The hair: magnificent
and entirely yours, in the sense that you paid for it. The tunic: a
size smaller than regulation, for the shoulders. You give yourself a
wink. Your reflection winks back. Classic.""")])
R('bridge', 'flirt mirror', [], [say("""
You murmur sweet nothings at your reflection. It agrees with every
word. This is your best relationship yet.""")])
R('bridge', 'look prim', [], [say("""
P.R.I.M. (Primary Recording and Instruction Module) peers at you
over a pair of virtual pince-nez. Her expression is that of a
governess who has just found a frog in her tea, and the frog is you.""")])
R('bridge', 'talk prim', [noflag('clamp_off')], [say("""
P.R.I.M.: "Good morning, Captain. While you were doing your hair, we
were clamped. Parking here is forbidden. Parking anywhere on this
moon is forbidden. The fine is five hundred credits; you have three.
I suggest you go outside and charm someone. I know. I'm sorry
too.\"""")])
R('bridge', 'talk prim', [flag('clamp_off'), noflag('found_invite')], [say("""
P.R.I.M.: "The clamp is off. Bravo. Where would you like to go? We
have no orders, no destination and no money, so do choose
somewhere cheap.\"""")])
R('bridge', 'talk prim', [flag('found_invite'), noflag('flown')], [say("""
P.R.I.M.: "I see you've acquired someone else's invitation to a
gala. The coordinates of Pleasure Station Halcyon are on the back.
Say the word, Captain. Specifically, say FLY.\"""")])
R('bridge', 'talk prim', [flag('flown')], [say("""
P.R.I.M.: "Do try not to cause a diplomatic incident. Or, failing
that, try to cause a small one.\"""")])
R('bridge', 'flirt prim', [], [say("""
"P.R.I.M., has anyone told you you've got a beautiful interface?"|
P.R.I.M.: "Yes. A technician, while installing me. He also said
I'd have to work with you, and then he laughed for some time.\"""")])

R('bridge', 'fly', [flag('flown')], [say("""
P.R.I.M.: "We're already docked at Halcyon. The gala is that way.
Go and be dazzling.\"""")])
R('bridge', 'fly', [noflag('clamp_off')], [say("""
You throw the throttle forward. The Fabulous roars, strains, and
goes nowhere, held fast by the clamp. Somewhere outside a droid
writes you another ticket.""")])
R('bridge', 'fly', [noflag('found_invite')], [say("""
P.R.I.M.: "Fly where, Captain? I need coordinates. Pointing the nose
at something shiny is not a flight plan.\"""")])
R('bridge', 'fly', [], [setf('flown'), points('flown', 10), say("""
You drop into the captain's chair and point dramatically at the
viewport. "P.R.I.M.! Pleasure Station Halcyon! Maximum velocity!"|
P.R.I.M.: "Coordinates laid in from your stolen invitation. Engaging
at a sensible velocity." The moon falls away. Stars stream past.
Somewhere, a gala awaits its hero. Or rather, a hero awaits a gala.
Either way, you've arrived. The Fabulous docks at Halcyon.""")])
R('bridge', 'push button', [], [die("""
You press the big red button. It turns out to be the ejector seat,
which would have been fine if you'd been in the seat. Instead the
button ejects you, alone and without a suit, through a hatch you
didn't know was there. You are now the most handsome object in this
orbit. Briefly.""")])
R('bridge', 'look button', [], [say("""
A big red button with no label. P.R.I.M. once said that it is "for
emergencies only" and then refused to elaborate.""")])
R('bridge', 'look chair', [], [say("""
The captain's chair, with your initials embroidered on the headrest
in gold. You had them added yourself.""")])
R('bridge', 'sit chair', [], [say("""
You settle into the captain's chair and steeple your fingers
meaningfully. Nothing happens, but you look tremendous.""")])
R('bridge', 'look portrait', [], [say("""
A portrait of yourself in a gilt frame, painted by yourself, from a
photograph of yourself. It's not a perfect likeness. In real life
the jaw is even squarer.""")])
R('bridge', 'look hatch', [], [say("The hatch out of the ship. It's to the right.")])
R('bridge', 'look viewport', [noflag('flown')], [say("""
Outside: a grey moon, a scratched dome, a lot full of impounded
ships and one large yellow clamp attached to yours.""")])
R('bridge', 'look viewport', [flag('flown')], [say("""
Outside: the gleaming spokes of Pleasure Station Halcyon against the
violet swirl of the Velvet Nebula.""")])
G.vocab('viewport window porthole')
G.vocab('portrait painting picture')
G.vocab('mirror reflection')
G.vocab('prim computer screen')
G.vocab('button')
G.vocab('chair seat')
G.vocab('hatch airlock')

R('bridge', 'EXITR', [nearx(110, 123), flag('flown')], [goto('concourse', 6, 470)])
R('bridge', 'EXITR', [nearx(110, 123)], [goto('lot', 16, 452)])

# ---------------------------------------------------------------------
# impound lot 9

R('lot', 'ENTER', [noflag('seen_lot')], [setf('seen_lot'), say("""
As you stride down the ramp, the clamp droid's siren whoops once.
"CITIZEN. THIS VESSEL IS IMPOUNDED. HAVE A NICE DAY.\"""")])
R('lot', 'look clamp', [noflag('clamp_off')], [say("""
A yellow wheel clamp the size of a hot tub, padlocked onto the
Fabulous's landing strut. It's the least flattering accessory the
ship has ever worn.""")])
R('lot', 'look clamp', [flag('clamp_off')], [say("The clamp is gone. The Fabulous is free and fabulous again.")])
R('lot', 'look unit', [], [say("""
UNIT 7, the clamp droid: a filing cabinet on treads, with a siren on
its head and a clamp for an arm. It has the soul of a parking meter
and the warmth of one too.""")])
R('lot', 'talk unit', [noflag('clamp_off')], [say("""
UNIT 7: "THE FINE IS FIVE HUNDRED CREDITS. ALTERNATIVELY, PRESENT
FORM 9-B, RELEASE OF IMPOUNDED VESSEL, BEARING AN OFFICIAL STAMP.
FORMS ARE AVAILABLE IN THE OFFICE. THE OFFICE IS OPEN. THE OFFICE IS
ALWAYS OPEN.\"""")])
R('lot', 'talk unit', [flag('clamp_off')], [say('UNIT 7: "MOVE ALONG, CITIZEN."')])
R('lot', 'flirt unit', [], [say("""
You lean on UNIT 7 and murmur, "Anyone ever tell you you've got
lovely treads?"|
UNIT 7: "FLIRTING WITH AN OFFICER OF THE IMPOUND IS AN ADDITIONAL
FINE OF TWELVE CREDITS." It prints a ticket and sticks it to your
forehead.""")])
R('lot', 'give form unit', [has('form'), flag('stamped')],
  [destroy('form'), setf('clamp_off'), points('clamp', 15), say("""
UNIT 7 scans the form. Its siren turns a happy green. "FORM 9-B.
STAMPED. APPROVED. PROCESSING." With a clank and a hiss the clamp
springs open and the droid drags it off to the corner. "THANK YOU
FOR CHOOSING IMPOUND LOT 9. PLEASE DO NOT COME AGAIN.\"""")])
R('lot', 'show form unit', [has('form'), flag('stamped')],
  [destroy('form'), setf('clamp_off'), points('clamp', 15), say("""
UNIT 7 scans the form. Its siren turns a happy green. "FORM 9-B.
STAMPED. APPROVED. PROCESSING." With a clank and a hiss the clamp
springs open and the droid drags it off to the corner. "THANK YOU
FOR CHOOSING IMPOUND LOT 9. PLEASE DO NOT COME AGAIN.\"""")])
R('lot', 'give form unit', [has('form')], [say("""
UNIT 7: "THIS FORM IS NOT STAMPED. I AM NOT AN ANIMAL.\"""")])
R('lot', 'show form unit', [has('form')], [say("""
UNIT 7: "THIS FORM IS NOT STAMPED. I AM NOT AN ANIMAL.\"""")])
R('lot', 'pay unit', [], [say("""
You offer UNIT 7 your three credits and a coupon for half off a hair
transplant. "INSUFFICIENT," it says, and keeps the coupon.""")])
R('lot', 'spray unit', [has('spray')], [die("""
You spray UNIT 7 right in its sensor array. It sneezes, which you
didn't know droids could do, and then classifies you as a vehicle
resisting impound. The clamp arm swings. When it's finished, you are
a neat yellow-clamped cube with very good hair.""")])
R('lot', 'use spray unit', [has('spray')], [die("""
You spray UNIT 7 right in its sensor array. It sneezes, which you
didn't know droids could do, and then classifies you as a vehicle
resisting impound. The clamp arm swings. When it's finished, you are
a neat yellow-clamped cube with very good hair.""")])
R('lot', 'kick clamp', [], [say("""
You kick the clamp. The clamp wins. You hop around for a while in a
way that you hope looks like a victory dance.""")])
R('lot', 'take clamp', [], [say("It weighs more than your ship. And it's not your style.")])
R('lot', 'open clamp', [], [say("It's padlocked. UNIT 7 watches you with a red, unblinking optic.")])
R('lot', 'look sign', [], [say('The sign says: LOT 9. NO PARKING. ANYWHERE. EVER.')])
R('lot', 'look lane', [], [say("""
A landing lane, painted across the lot. A sign says KEEP CLEAR.
Cargo haulers come down here without much warning and without much
looking.""")])
R('lot', 'look ship', [], [say("""
The U.E.S. Fabulous: sleek, swept-finned, and decorated with a
tasteful decal of your own profile. She's small for a starship,
but as you always say, it's not the size of the ship.""")])
R('lot', 'look office', [], [say("A prefab office with a flickering sign: IMPOUND OFFICE. It's to the right.")])
R('lot', 'look planet', [], [say("A ringed gas giant hangs over the dome. It's lovely. It's also the only lovely thing here, apart from you.")])
G.vocab('clamp boot')
G.vocab('unit droid robot seven officer')
G.vocab('sign')
G.vocab('lane stripe stripes')
G.vocab('ship fabulous vessel')
G.vocab('office building')
G.vocab('planet moon dome sky')

R('lot', 'TURN', [nearx(66, 86), flag('lanewarn'), chance(45)], [die("""
A shadow grows around you. You look up just in time to see the
underside of a cargo hauler marked FRAGILE. It lands exactly where
you were standing, which is where you are still standing. The
driver doesn't notice. Nobody ever reads the KEEP CLEAR signs.""")])
R('lot', 'TURN', [nearx(66, 86), noflag('lanewarn')], [setf('lanewarn'), say("""
You're standing in the landing lane. A distant engine whine suggests
this is not a good place for a nap, or a pose.""")])

R('lot', 'EXITL', [nearx(0, 4)], [goto('bridge', 108, 470)])
R('lot', 'EXITR', [nearx(110, 123)], [goto('office', 4, 470)])

# ---------------------------------------------------------------------
# the impound office

R('office', 'ENTER', [noflag('seen_office')], [setf('seen_office'), say("""
A bell over the door goes PLINK. The clerk doesn't look up. Her name
badge says MARGO. Two of her hands are filing the nails of the other
four.""")])
R('office', 'look margo', [noflag('margo_gone')], [say("""
Margo: three eyes, six arms, a beehive like a coiled galaxy and the
expression of someone who has been at work since before your
grandfather was born, which, judging by the coffee machine, she has.""")])
R('office', 'look margo', [flag('margo_gone')], [say("Margo is in the back room with her coffee. You can hear her humming.")])
R('office', 'talk margo', [noflag('margo_gone')], [say("""
Margo: "Fine's five hundred. Or a stamped release form, which you
can't have, because forms are for paying customers, hon." She blows
on her nails. All twenty-four of them.""")])
R('office', 'talk margo', [flag('margo_gone')], [say("Margo's not here. She's on her break.")])
R('office', 'flirt margo', [noflag('margo_gone'), ctr_is('flirtm', 0)], [incc('flirtm'), say("""
You lean on the counter. "Hello, gorgeous. Are those eyes real?
Because I'd swear there are three of them and they're all looking at
me."|
Margo: "Two of them are looking at you. The third one's looking at
the clock.\"""")])
R('office', 'flirt margo', [noflag('margo_gone'), ctr_is('flirtm', 1)], [incc('flirtm'), say("""
"So, Margo. What does a lady like you do for fun around here?"|
Margo: "Fun? Honey, I'd settle for a coffee. That machine hasn't
worked since somebody's grandfather kicked it in the wrong place.
Bring me a cup and I'll love you forever. Or for fifteen minutes,
which is my break.\"""")])
R('office', 'flirt margo', [noflag('margo_gone')], [say("""
Margo: "Coffee first, sweet-talk later. That's the rule.\"""")])
R('office', 'ring bell', [], [say("""
PING. Margo, without looking up, points at the NOW SERVING sign. It
says 0000012. You don't have a ticket. Nobody has a ticket.""")])
R('office', 'look bell', [], [say("A brass bell. It exists to be ignored.")])
R('office', 'look machine', [noflag('kicked')], [say("""
A coffee machine labelled JAVA, est. 2291, and OUT OF ORDER. There's
a dent in its side shaped suspiciously like a boot.""")])
R('office', 'look machine', [flag('kicked')], [say("The coffee machine, now dribbling contentedly. You fixed it. With your foot.")])
R('office', 'kick machine', [noflag('kicked')], [setf('kicked'), place('coffee', 'office'),
                                               points('kick', 5), say("""
You aim a manly boot at the dent. The machine gurgles, clanks,
coughs up a puff of steam that smells like a burnt tyre, and fills a
cup with something black.""")])
R('office', 'kick machine', [], [say("You kick it again. It's already working. Now it's working nervously.")])
R('office', 'use machine', [noflag('kicked')], [say("""
You press every button. Nothing happens. The dent in its side seems
to be a hint.""")])
R('office', 'drink coffee', [present('coffee')], [die("""
You take a manly gulp of impound coffee. It is like drinking a
road. Your heart beats once, very loudly, and then decides it has
done enough for one lifetime. Margo looks up at last. "Oh, hon. Nobody
drinks it. We just use it to strip the floors.\"""")])
R('office', 'give coffee margo', [has('coffee'), noflag('margo_gone')],
  [destroy('coffee'), setf('margo_gone'), setc('margo', 5), points('coffee', 10), say("""
Margo's three eyes widen. "Is that... coffee? From the machine? Oh,
you beautiful man." She takes the cup in four hands and kisses you on
the cheek with a fifth. "Watch the desk, hon. I'm taking my break."
She vanishes into the back room. The counter is unattended.""")])
R('office', 'take form', [noflag('margo_gone'), here('form')], [say("""
A hand shoots out and slaps yours. Then another one, for emphasis.
"Paying customers, hon.\"""")])
R('office', 'take form', [flag('margo_gone'), here('form')], [get('form'), points('form', 5), say("""
With Margo away, you slide a release form out of the tray. Smooth.""")])
R('office', 'stamp form', [has('form'), flag('margo_gone'), noflag('stamped')],
  [setf('stamped'), points('stamp', 10), say("""
You seize the stamp, blow on it for luck, and bring it down on the
form with a heroic THUNK. APPROVED. You've never been approved of so
officially.""")])
R('office', 'use stamp form', [has('form'), flag('margo_gone'), noflag('stamped')],
  [setf('stamped'), points('stamp', 10), say("""
You seize the stamp, blow on it for luck, and bring it down on the
form with a heroic THUNK. APPROVED. You've never been approved of so
officially.""")])
R('office', 'stamp form', [has('form'), noflag('margo_gone')], [say("""
You reach for the stamp. Three eyes swivel towards you in unison.
You pretend you were reaching for a stretch.""")])
R('office', 'use stamp form', [has('form'), noflag('margo_gone')], [say("""
You reach for the stamp. Three eyes swivel towards you in unison.
You pretend you were reaching for a stretch.""")])
R('office', 'stamp form', [flag('stamped')], [say("It's already approved. Any more approved and it'd be smug.")])
R('office', 'use stamp form', [flag('stamped')], [say("It's already approved. Any more approved and it'd be smug.")])
R('office', 'stamp', [], [say("You stamp the counter. It is now APPROVED. That's no use to you.")])
R('office', 'use stamp', [], [say("You stamp the counter. It is now APPROVED. That's no use to you.")])
R('office', 'take stamp', [], [say("It's chained to the counter. Others have tried.")])
R('office', 'look bin', [noflag('found_invite')], [say("""
A LOST & FOUND bin. A sock is draped over the edge. There might be
something else in there, if you're brave enough to search it.""")])
R('office', 'examine bin', [noflag('found_invite')],
  [get('invitation'), setf('found_invite'), points('invite', 10), say("""
You rummage past a sock, half a sandwich and somebody's teeth. At the
bottom is an envelope with gold edges. Inside: an invitation to the
Velvet Nebula Gala on Pleasure Station Halcyon, for one CAPTAIN RICK
HAMMERSTONE. Hammerstone. Hammerstrom. Close enough. You pocket it.""")])
R('office', 'examine bin', [flag('found_invite')], [say("Just the sock. And the teeth. You leave them be.")])
R('office', 'look poster', [], [say('A poster of a grinning face: SMILE! YOU\'RE IMPOUNDED.')])
R('office', 'look counter', [], [say("A counter with a bell, a tray of forms and a rubber stamp.")])
R('office', 'look sock', [], [say("A lonely sock. You know how it feels.")])
G.vocab('margo clerk woman lady')
G.vocab('bell')
G.vocab('machine dispenser')
G.vocab('bin lost found')
G.vocab('poster')
G.vocab('counter desk tray')
G.vocab('sock')

R('*', 'TURN', [flag('margo_gone'), ctr_gt('margo', 0)], [decc('margo')])
R('office', 'TURN', [flag('margo_gone'), ctr_is('margo', 0)], [clrf('margo_gone'), say("""
Margo sweeps back in from her break, mug in hand, and settles behind
the counter. "Still here, hon?\"""")])
R('*', 'TURN', [flag('margo_gone'), ctr_is('margo', 0)], [clrf('margo_gone')])

R('office', 'EXITL', [nearx(0, 4)], [goto('lot', 116, 470)])

# ---------------------------------------------------------------------
# Halcyon: the concourse

R('concourse', 'ENTER', [noflag('seen_conc')], [setf('seen_conc'), say("""
The hatch hisses open onto the concourse of Pleasure Station
Halcyon. Music, perfume and the distant jingle of slot machines. A
place where a man like you can truly be appreciated.""")])
R('concourse', 'look fountain', [], [say("""
A winged robot cherub spits water into a basin full of coins. A
small plaque reads WISHES ARE NON-REFUNDABLE.""")])
R('concourse', 'take coin', [], [say("""
You reach into the fountain. A recorded voice says "THEFT OF WISHES
IS A CLASS TWO OFFENCE." You withdraw your hand and your dignity.""")])
R('concourse', 'drink fountain', [], [say("""
You take a sip from the fountain. It tastes of coins and regret. You
won't do that again.""")])
R('concourse', 'look kiosk', [], [say("An information kiosk with a cheerful face on a stalk.")])
R('concourse', 'talk kiosk', [], [say("""
KIOSK: "Welcome to Halcyon! Tonight: the Velvet Nebula Gala, hosted
by Ambassador Solenne Vey! Strictly formal dress! Stitches & Bolts,
right behind you, can make you presentable in minutes! Results not
guaranteed in your case!\"""")])
R('concourse', 'flirt kiosk', [], [say("""
KIOSK: "I'm flattered! I'm also a kiosk! Have you considered our
range of guided tours?\"""")])
R('concourse', 'look window', [], [say("""
The Velvet Nebula fills the window in swirls of violet and rose.
Poets have written about it. You have mostly written about
yourself.""")])
R('concourse', 'look shop', [], [say('A shop at the back: STITCHES & BOLTS. Walk up to its door to go in.')])
G.vocab('fountain cherub basin water')
G.vocab('coin coins wish wishes')
G.vocab('kiosk info information')
G.vocab('nebula')
G.vocab('shop stitches bolts tailors')
G.vocab('window', 'viewport')

R('concourse', 'EXITL', [nearx(0, 4)], [goto('bridge', 108, 470)])
R('concourse', 'EXITR', [nearx(110, 123)], [goto('promenade', 4, 470)])
R('concourse', 'EXITU', [nearx(28, 44)], [goto('tailor', 60, 540)])

# ---------------------------------------------------------------------
# Stitches & Bolts

R('tailor', 'ENTER', [noflag('seen_tailor')], [setf('seen_tailor'), say("""
The robo-tailor spins around, eight arms flourishing. "Welcome,
welcome! Oh dear. Oh my. Oh, we have work to do.\"""")])
R('tailor', 'look tailor', [], [say("""
A robo-tailor: a domed head, a pair of kind, judgemental eyes and
arms ending in scissors, needles, a tape measure and a small steam
iron.""")])
R('tailor', 'talk tailor', [noflag('got_tux')], [say("""
TAILOR: "A tuxedo for the gala? Of course! Nine hundred credits. Or,
between artists, something of equivalent value. I do adore rare
metals. Heavy, shiny ones.\"""")])
R('tailor', 'talk tailor', [flag('got_tux')], [say("""
TAILOR: "Go! Dazzle! And please, never tell anyone where you bought
the corset.\"""")])
R('tailor', 'flirt tailor', [], [say("""
"You've got good hands. All eight of them."|
TAILOR: "Flattery won't get you a discount. Though it did get you a
free lint-roll." It lint-rolls you vigorously.""")])
R('tailor', 'give medals tailor', [has('medals')], [destroy('medals'), get('tux'), setf('got_tux'),
                                                    points('trade', 15), say("""
The tailor turns the medals over in its hands. "Participation...
Participation... Third Runner-Up, Moustache... Participation." Its
eyes glow. "But the ALLOY! Darling, this is gorgeous." The medals
vanish into a small furnace in its chest. Arms blur. Tape measures
fly. In four seconds you are holding a tuxedo of such elegance that
the mannequins look embarrassed.""")])
R('tailor', 'show medals tailor', [has('medals')], [say("""
TAILOR: "Ooh. Shiny. Heavy. Shall we talk about a trade?\"""")])
R('tailor', 'look mannequin', [], [say("Two mannequins in tuxedos. They have the posture you've always wanted.")])
R('tailor', 'take mannequin', [], [say("TAILOR: \"Hands off the merchandise. Unless you've got nine hundred credits.\"")])
R('tailor', 'buy tux', [noflag('got_tux')], [say("""
TAILOR: "Nine hundred credits, darling. Or something heavy and
shiny. I'm not fussy about the provenance.\"""")])
R('tailor', 'look mirror', [], [say("""
The three-way mirror shows you three Brick Hammerstroms. It's the
best party you've been to in years.""")])
R('tailor', 'look cloth', [], [say("Bolts of cloth: velvet, satin, and something that shimmers when it thinks you aren't looking.")])
G.vocab('tailor')
G.vocab('mannequin mannequins dummy dummies')
G.vocab('cloth bolt fabric')

R('tailor', 'EXITD', [], [goto('concourse', 36, 428)])

# ---------------------------------------------------------------------
# the promenade

R('promenade', 'ENTER', [noflag('seen_prom')], [setf('seen_prom'), say("""
The doorbot turns its monocle on you and its voice drops by an
octave of disapproval. "Good evening.\"""")])
R('promenade', 'look doorbot', [], [say("""
VR-3000, the doorbot: nine feet of polished snobbery in a bow tie,
with a monocle it has no optical need for. It has turned away
better men than you. Technically, it has turned away everyone.""")])
R('promenade', 'talk doorbot', [noflag('let_in')], [say("""
DOORBOT: "The Velvet Nebula Gala is by invitation only, and formal
dress is required. You appear to have neither, sir, and I use the
word sir loosely.\"""")])
R('promenade', 'talk doorbot', [flag('let_in')], [say('DOORBOT: "Do go in, Captain. Do try the punch."')])
R('promenade', 'flirt doorbot', [], [say("""
You adjust your tunic. "Hey there, tall, dark and polished."|
DOORBOT: "I am programmed to be immune to charm, sir. In your case
the programming was hardly necessary.\"""")])
R('promenade', 'show invitation doorbot', [has('invitation'), notworn('tux')], [say("""
DOORBOT: "An invitation, how nice. The dress code, however, is
formal. You are wearing a tight jumpsuit with a star on it. Come
back when you're dressed, sir. Or don't.\"""")])
R('promenade', 'give invitation doorbot', [has('invitation'), notworn('tux')], [say("""
DOORBOT: "An invitation, how nice. The dress code, however, is
formal. You are wearing a tight jumpsuit with a star on it. Come
back when you're dressed, sir. Or don't.\"""")])
R('promenade', 'show invitation doorbot', [has('invitation')], [setf('asked_name'), say("""
The doorbot studies the invitation through its monocle. "Captain
Rick Hammerstone, Hero of the Garnet Expanse." It looks you up and
down, slowly. "And you are... Captain Hammerstone?"|
(Tell it your name: SAY followed by a name.)""")])
R('promenade', 'give invitation doorbot', [has('invitation')], [setf('asked_name'), say("""
The doorbot studies the invitation through its monocle. "Captain
Rick Hammerstone, Hero of the Garnet Expanse." It looks you up and
down, slowly. "And you are... Captain Hammerstone?"|
(Tell it your name: SAY followed by a name.)""")])

LET_IN = [setf('let_in'), points('let_in', 15), say("""
"Rick Hammerstone," you say, with the easy confidence of a man who is
lying. "Hero of the, er, whatsit."|
The doorbot's monocle whirs. "Of course, Captain. Forgive me. You're
shorter in the holograms." The velvet rope lifts. The great doors
swing open.""")]
WRONG_NAME = [clrf('asked_name'), say("""
DOORBOT: "There is no such name on the list, sir. I'd remember it. I
have a good memory for names, and an even better one for faces I'd
like to forget." It lowers the invitation like a guillotine.
(Perhaps a different name would go down better.)""")]
for pat in ('say hammerstone', 'say rick', 'say rick hammerstone',
            'say doorbot hammerstone', 'say doorbot rick', 'say yes',
            'hammerstone', 'rick hammerstone', 'rick', 'yes'):
    R('promenade', pat, [flag('asked_name'), noflag('let_in')], LET_IN)
for pat in ('say brick', 'say hammerstrom', 'say brick hammerstrom',
            'say doorbot brick', 'say doorbot hammerstrom', 'say no',
            'brick', 'hammerstrom', 'brick hammerstrom', 'no'):
    R('promenade', pat, [flag('asked_name'), noflag('let_in')], WRONG_NAME)
G.vocab('yes yeah yep')
G.vocab('no nope')
R('promenade', 'look doors', [], [say("""
The grand doors of the Velvet Nebula ballroom, gilt and enormous,
behind a velvet rope and a doorbot.""")])
R('promenade', 'look rope', [], [say("A velvet rope, the most powerful barrier in the known universe.")])
R('promenade', 'take rope', [], [say('DOORBOT: "I wouldn\'t, sir." You don\'t.')])
R('promenade', 'look poster', [], [say("""
One poster shows Ambassador Solenne Vey: PEACE, POISE, PUNCH. The
other says HALCYON CASINO: LOSE BIG, SMILE BIGGER.""")])
R('promenade', 'look plant', [], [say("Alien plants with eyes on stalks. They watch you pass. They look unimpressed. Everyone here's a critic.")])
G.vocab('doorbot bouncer doorman vr-3000 vr')
G.vocab('doors door entrance ballroom gala')
G.vocab('rope')
G.vocab('plant plants pot')

R('promenade', 'EXITR', [nearx(88, 123), flag('let_in')], [goto('ballroom', 4, 480)])
R('promenade', 'EXITR', [nearx(88, 123)], [say("""
The doorbot glides into your path with a sound like a sneer. "The
gala is by invitation only, sir.\"""")])
R('promenade', 'EXITL', [nearx(0, 4)], [goto('concourse', 114, 470)])

# ---------------------------------------------------------------------
# the ballroom

R('ballroom', 'ENTER', [noflag('seen_ball')], [setf('seen_ball'), setc('toast', 8), say("""
The doors close behind you. As you pause to let the room take you
in, you overhear the caped gentleman murmuring into his moustache:
"...and once she drinks the punch, the Docility Drops will have her
signing anything I like. Then to my shuttle, and the treaty is
MINE." The Ambassador turns to him. "I'll take a glass of punch for
the toast shortly, Baron.\"""")])
R('ballroom', 'look ambassador', [], [say("""
Ambassador Solenne Vey of the Orchid Concord: tall, serene, with a
crested headdress and a gown that seems to be made of starlight.
She is, without question, out of your league. You've never let that
stop you before.""")])
R('ballroom', 'talk ambassador', [noflag('spoiled')], [say("""
AMBASSADOR: "Captain... Hammerstone, isn't it? I've heard so much
about you. You're shorter than I imagined. Do excuse me, I must
prepare for the toast.\"""")])
R('ballroom', 'flirt ambassador', [noflag('spoiled'), ctr_is('flirta', 0)], [incc('flirta'), say("""
"Ambassador. Do you believe in love at first sight, or should I walk
past again?"|
She considers you as if you were a minor clerical error. "Walk
past, I think, Captain.\"""")])
R('ballroom', 'flirt ambassador', [noflag('spoiled'), ctr_is('flirta', 1)], [incc('flirta'), say("""
"Is it hot in here, or is it just your diplomatic immunity?"|
The Ambassador smiles the smile of a woman composing a complaint to
your superiors. The Baron twirls his moustache at you. One end comes
loose. He presses it back.""")])
R('ballroom', 'flirt ambassador', [noflag('spoiled')], [die("""
You go for the full Hammerstrom: the eyebrow, the lean, and the line
about the stars being jealous. The Ambassador makes a small gesture.
Two very large gentlemen from the Orchid Concord security detail
lift you by the elbows, carry you briskly through a side door, and
introduce you to the station's airlock. You leave the gala
spectacularly, at escape velocity.""")])
R('ballroom', 'look baron', [], [say("""
Baron Grell: a top hat, a cape, and a moustache with the
architectural ambition of a suspension bridge. It's not on quite
straight. Neither is he.""")])
R('ballroom', 'talk baron', [], [say("""
BARON: "Baron Grell, humble trade envoy and... part-time dentist. Run
along, little captain. The grown-ups are making history.\"""")])
R('ballroom', 'flirt baron', [], [say("""
You give the Baron your best smoulder. He gives you his. His is
better. You're quietly furious about it.""")])
R('ballroom', 'look punch', [noflag('spoiled')], [say("""
A great crystal bowl of punch, faintly blue at the bottom in a way
that punch shouldn't be. A ladle leans in it.""")])
R('ballroom', 'look punch', [flag('spoiled')], [say("The punch has set into a wobbling blue jelly. Nobody will be drinking that tonight.")])
R('ballroom', 'drink punch', [noflag('spoiled')], [die("""
You ladle up a glass and knock it back. It's sweet, fruity and
blue. A wonderful calm spreads through you. You'd like to sign
something. Anything. The Baron hands you a pen and a stack of papers,
and you happily sign away your ship, your rank and your toupee.
You'll spend the rest of your days as his footstool, very calmly.""")])
R('ballroom', 'drink punch', [flag('spoiled')], [say("You try to drink it. It wobbles at you.")])
R('ballroom', 'take punch', [], [say("The bowl is enormous. And you don't want to be seen carrying punch at a gala. Somebody might think you're staff.")])
for pat in ('spray punch', 'use spray punch', 'throw spray punch'):
    R('ballroom', pat, [has('spray'), noflag('spoiled')],
      [setf('spoiled'), setc('baron', 4), points('spoiled', 20), say("""
While nobody is looking, you empty the whole can of HOLD-FAST into
the punch. It sets in seconds into a wobbling blue jelly, just as
the label promised. The Ambassador peers at it. "How... avant-garde."|
The Baron's moustache quivers with fury. "CURSES! Then we shall do
this the OLD-fashioned way!" He seizes the Ambassador by the wrist
and drags her towards the side door!""")])
R('ballroom', 'look ink', [], [say("""
Ink, the bartender: an octopus in a waistcoat, mixing four drinks at
once and judging you with both eyes.""")])
R('ballroom', 'talk ink', [noflag('spoiled')], [say("""
INK: "Evening, sir. If I may, I wouldn't touch the punch. The
gentleman with the hat tipped a little blue bottle into it. A hero
might find a way to make that punch... undrinkable. Not that I see
any heroes about.\"""")])
R('ballroom', 'talk ink', [flag('spoiled')], [say('INK: "Bold move with the punch, sir. Now what?"')])
R('ballroom', 'buy drink', [], [say("""
INK: "One Nebula Fizz." It slides across a glass that glows. You take
a sip. You can hear colours. You put it down carefully.""")])
R('ballroom', 'flirt ink', [], [say('INK: "Sir, I have eight arms and every one of them is busy."')])
R('ballroom', 'look guests', [], [say("Diplomats, debutantes and at least one man made of moss. None of them looks at you twice. Or once.")])
R('ballroom', 'look chandelier', [], [say("A chandelier the size of your ship, and considerably better maintained.")])
G.vocab('ambassador solenne vey')
G.vocab('baron grell gentleman man moustache')
G.vocab('punch bowl ladle')
G.vocab('ink bartender octopus barman bar')
G.vocab('drink cocktail fizz')
G.vocab('guests crowd people')
G.vocab('chandelier')

for pat in ('throw toupee baron', 'use toupee baron', 'throw toupee'):
    R('ballroom', pat, [has('toupee'), flag('spoiled'), noflag('foiled')],
      [setf('foiled'), points('win', 25), win("""
In a single fluid motion, you whip off your toupee and fling it,
spinning, across the ballroom. It lands with a wet SLAP on the
Baron's face. He shrieks. "A RIGELLIAN HAIR-SPIDER! GET IT OFF!" He
lets go of the Ambassador, staggers backwards, trips over his cape
and lands bottom-first in the jellied punch, where the HOLD-FAST
holds him fast. His moustache falls off. Security drags him away,
bowl and all.|
The room is silent. Every eye turns to you, and to your gleaming
scalp. Then the Ambassador begins to applaud, and the whole room
joins in.|
"Captain Hammerstone," she says, "you saved me. And the treaty."|
"Hammerstrom, ma'am. Brick Hammerstrom." You flash the smile.|
She leans down and kisses your cheek. Then she hands you a small
slip of paper. "By the way, Captain. Is that your ship in berth 44?
It's in a loading zone."|
It's a parking ticket. Somewhere far away, P.R.I.M. says, "I did
warn you."|
** THE END **""")])
R('ballroom', 'throw toupee *', [has('toupee'), noflag('spoiled')], [say("""
You fling your toupee across the ballroom. It lands in a potted
fern. A hush falls. Everyone looks at your head. You retrieve it with
as much dignity as you can, which is none.""")])
R('ballroom', 'throw toupee', [has('toupee'), noflag('spoiled')], [say("""
You fling your toupee across the ballroom. It lands in a potted
fern. A hush falls. Everyone looks at your head. You retrieve it with
as much dignity as you can, which is none.""")])
R('ballroom', 'spray baron', [has('spray')], [say("""
Hairspray a nobleman at a diplomatic gala? Security would have you
out of an airlock before he'd finished coughing.""")])
R('ballroom', 'spray baron', [hasnt('spray'), flag('spoiled')], [say("The can's empty. All of it is in the punch.")])
R('ballroom', 'spray ambassador', [], [say("You would never. The hair of a lady is sacred to you.")])

R('ballroom', 'TURN', [flag('spoiled'), noflag('foiled'), ctr_is('baron', 1)], [die("""
The Baron bundles the Ambassador through the side door and into a
waiting shuttle, cackling. By the time you find the door handle,
they're a dot in the nebula. The treaty is signed under duress, the
Orchid Concord blames Earth, and Earth blames the only Earth captain
in the room. You spend the next forty years running a laundry on a
penal asteroid. The shirts, at least, are very well pressed.""")])
R('ballroom', 'TURN', [flag('spoiled'), noflag('foiled'), ctr_gt('baron', 1)], [decc('baron'), say("""
The Baron drags the struggling Ambassador across the dance floor
towards the side door! He's not getting any less evil. Do something,
Captain!""")])
R('ballroom', 'TURN', [noflag('spoiled'), ctr_gt('toast', 1)], [decc('toast')])
R('ballroom', 'TURN', [noflag('spoiled'), ctr_is('toast', 3)], [say("""
A chime sounds. "Ladies, gentlemen and others," says the Baron, "the
toast will begin shortly!" He eyes the punch bowl.""")])
R('ballroom', 'TURN', [noflag('spoiled'), ctr_is('toast', 1)], [die("""
The chime sounds for the toast. The Ambassador lifts a glass of
punch, drinks, and smiles a strange, gentle smile. "Baron," she says
dreamily, "I'll sign anything you like." Within the hour the Orchid
Concord has ceded three star systems to Baron Grell, and the Baron's
first act is to have you thrown out for "loitering in a tuxedo".
Some heroes arrive too late. You arrived on time and stood around.""")])

R('ballroom', 'EXITL', [nearx(0, 4), flag('spoiled'), noflag('foiled')], [say("""
Leave now? The Ambassador is being dragged off by a villain with a
removable moustache! Even you can see this is the moment.""")])
R('ballroom', 'EXITL', [nearx(0, 4)], [goto('promenade', 90, 470)])
