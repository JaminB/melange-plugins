-- What Mentat's worms say: persona -> event -> 8 lines, one a row. The sim picks the number (mod/sim/main.lua lists the
-- events), so every event needs exactly 8. At most 60 characters, plain ASCII, no name of a Dune character or house.
-- tools/build_lua.py copies this file into client/init.lua: run it after an edit.
return {
  sardaukar = {
    turn = [[
Forward. Always forward.
Draw steel. No quarter.
We were born for this hour.
Stand still. It hurts less.
The line advances.
I see targets, not worms.
Pain is our drill sergeant.
Close in. Finish it.]],
    kill = [[
One more for the count.
He died standing. Good.
Next.
You call that a soldier?
The weak leave early.
Strike his name off.
Burial detail! Over there.
We trained on harder dirt.]],
    big = [[
That one reached the bone.
Feel the hammer!
Still standing? We'll fix that.
A proper blow, that.
Break them!
Your armor was paper.
Remember who hit you.
Half dead is half done.]],
    hit = [[
Is that your best?
Good. Now I'm awake.
I've had worse at breakfast.
Blood. Finally.
You'll pay double.
A scratch. Form up!
Pain noted. Pain ignored.
You woke the legion.]],
    ally = [[
Close the gap!
He fell facing forward.
A brother down. Ten for one.
No tears. Revenge.
His post is mine now.
They will answer for that.
One less of us. Angrier too.
Remember him with steel.]],
    miss = [[
Learn to aim, recruit.
I felt a breeze.
Was that for me?
You missed. I won't.
Wasted powder.
Stand closer. You'll need it.
My drill master aimed worse. Once.
Cowards always miss.]],
    plugin = [[
New steel. Same orders.
Requisition approved.
From the deep armory!
The quartermaster outdid himself.
Issued this morning.
Let's see how it kills.
Field test!
This one isn't in the manual.]],
    exec = [[
Kneel.
Sentence carried out.
By order of the legion.
No appeal.
A clean cut. Be grateful.
So ends a deserter.
Hold still, soldier.
The legion collects.]],
    drown = [[
Soldiers should swim.
Over the side with him!
The sea takes prisoners. We don't.
Man overboard. Carry on.
Wash off the shame.
Retreat by water? Coward.
Deep enough for a grave.
That is one way to surrender.]],
    cursed = [[
Sand will not hold the legion!
Dig in? Not like this!
Then we fight where we stand.
I have stood worse ground.
The desert wants a duel.
Hold the line. No choice now.
Curse me? Get in the queue.
My boots! The sand has my boots!]],
  },
  tactician = {
    turn = [[
Computing.
Options narrowed to one.
Variables accounted for.
Proceeding with plan B. It's better.
Your position is suboptimal.
Wind noted. Range noted.
This follows, logically.
Reviewing your mistakes.]],
    kill = [[
As projected.
Remove one from the total.
Probability: one hundred percent.
The equation simplifies.
That piece is off the board.
Expected outcome.
Solved.
A forced move, really.]],
    big = [[
Within tolerance.
Margin of error: yours.
Damage exceeds estimate. Pleasant.
Angle confirmed.
The numbers favored this.
Efficient.
Note the arc.
Theory, meet practice.]],
    hit = [[
An anomaly. Adjusting.
I had you at nine percent.
Noted. Filed. Remembered.
Statistically, you got lucky.
That was the other branch.
Recalculating.
A useful data point.
Acceptable loss.]],
    ally = [[
A costly exchange.
The model needs revision.
I had a use for him.
Down one term.
Regrettable. Continue.
Sacrifice was plan D.
Balance will be restored.
That was not in the estimate.]],
    miss = [[
Off by a rounding error.
Your math needs work.
Predictable. So I predicted it.
Carry the one next time.
I'd have led the target.
Close only counts in theory.
Consider the wind.
Error: yours.]],
    plugin = [[
An untested variable.
The literature is thin on this.
Beginning the experiment.
Let us gather data.
Novel. Let's measure it.
I read the instructions.
Hypothesis: it hurts.
Peer review pending.]],
    exec = [[
Q.E.D.
Subtraction, precisely.
The proof is complete.
A clean division.
One cut. No remainder.
Conclusive.
The final term.
An elegant reduction.]],
    drown = [[
Displacement equals one worm.
Buoyancy: insufficient.
The water was the weapon.
Gravity does the rest.
You neglected the shoreline.
Depth exceeds height. Sorry.
A fluid solution.
He failed the float test.]],
    cursed = [[
Friction: total.
I misjudged the clock.
Mobility is now zero. Interesting.
The sand has a longer plan.
Stationary. Still correct.
A constraint. I work with those.
Time was the variable.
This was my fault, by the numbers.]],
  },
  fremen = {
    turn = [[
Walk softly. Strike once.
The ground speaks to me.
I can wait longer than you.
Patience, then thunder.
The desert chose me first.
Read the dunes. Read the enemy.
Every stone here is mine.
Water for my friends. None for you.]],
    kill = [[
The sand covers all.
His water goes to the tribe.
He walked too loudly.
Rest shallow.
The dunes keep what they take.
One less drinker.
You should have listened to the wind.
Quick. That was a kindness.]],
    big = [[
The storm finds you.
Feel the desert's hand.
You bleed good water.
Your shade is gone.
That was the first gust.
Stone breaks. So do you.
The knife was patient.
Now you know this land.]],
    hit = [[
Sand scours. I remain.
I've slept on worse.
You spilled my water.
That debt is written in sand.
Heat has struck me harder.
I do not forget footprints.
Come closer and try.
The desert teaches pain early.]],
    ally = [[
His water stays with us.
The tribe remembers.
We will sing for him tonight.
You owe us a life.
Go to the deep dunes, friend.
Grief later. Work now.
The sand knows his name.
A well has run dry.]],
    miss = [[
You shoot like a townsman.
The wind is on my side.
You hit the desert. It noticed.
I had already moved.
Even the dust laughed.
You waste water and shot.
Try looking for me first.
Sand in your eyes?]],
    plugin = [[
A gift from the deep sand.
The old ones hid this well.
It burns like noon.
This the desert taught me.
Dug up for you alone.
Not all wells hold water.
Smell that? Run.
The caravan left this behind.]],
    exec = [[
The knife does not go home dry.
Be still. It is custom.
Your water is ours.
The tribe has judged.
An old way. A quick way.
Close your eyes, outlander.
One breath. Then none.
This blade was promised.]],
    drown = [[
So much water. So little use.
What a waste of both.
He drank too deep.
All that water, and none for us.
A rich man's death.
The sea is a bad desert.
I could never love that much water.
He asked for a drink.]],
    cursed = [[
The sand calls in its debt.
I know this grip. Be calm.
Old friend, let go of my tail.
The desert takes its own.
We lingered too long.
Never stand where it sleeps.
I taught this lesson. Badly.
Bury me facing the enemy.]],
  },
  reaver = {
    turn = [[
Who wants to scream first?
I smell fear and fertilizer.
Pick a favorite. I'll take it.
Oh, this will be messy.
Run. I like it when they run.
Teeth out!
Say goodbye to something.
Dinner is served.]],
    kill = [[
Hah! In pieces!
Did he have family? Good.
Again! Again!
I'm keeping the hat.
What a lovely noise he made.
Sweep him up.
Weep louder. I can't hear you.
He popped! They never pop!]],
    big = [[
Ooh, that left a hole.
Look at you leak!
Don't die yet. I'm enjoying this.
Crunch!
Where does it hurt? Everywhere?
I'll have the other half later.
Beg. Go on.
That's coming off in a bandage.]],
    hit = [[
I'll wear you for that.
Ha! Harder!
You hit like a nursemaid.
Oh, you're last now. Last and slow.
I bite back.
That tickled. You won't.
I'm adding you to the list.
My blood? On MY face?]],
    ally = [[
He was slow anyway.
More meat for me.
I was going to eat him!
Useless. Even at dying.
Now I need a new footstool.
Somebody bleeds for that.
He owed me money!
Fine. I'll do it all myself.]],
    miss = [[
Blind as well as ugly!
Missed! Now it's my turn.
Nearly. Cry about it.
Is your gun scared too?
Shake less when you aim.
Aw. So close to mattering.
I'll show you how it's done.
Do it again. I dare you.]],
    plugin = [[
I've been saving this for a birthday.
It's illegal. Everywhere.
Ooh, what does this one melt?
My new favorite!
Stand still for the toy.
I stole it. Now share it.
Handle with no care.
Somebody hold my pliers.]],
    exec = [[
Off with it!
Smile for the shovel.
Don't lose your head. Oh.
I've waited all match for this.
Lovely neck. Shame.
This is the good part!
One for the mantelpiece.
Shh. Shh. Chop.]],
    drown = [[
Glub, glub, goodbye!
Bubbles! I love the bubbles.
Sink, you lump!
The fish send thanks.
Look at him flap!
Can't scream down there, can you?
Bath time!
Straight to the bottom feeder's club.]],
    cursed = [[
Get it off! Get it OFF!
I'll bite the desert!
Who do I kill for this?
Something has my tail. I'm jealous.
Dirt! I'll murder dirt!
Fine. They can come to me.
I'd gnaw it off. I might.
This is not how I torture people.]],
  },
  ["bene-gesserit"] = {
    turn = [[
You have already decided to lose.
I have seen this turn before.
Breathe. It is nearly your last.
Do sit down. This concerns you.
We plan in generations.
Which of you will betray the others?
You will move left. They all do.
I ask so little. Merely everything.]],
    kill = [[
He was told.
One thread cut. The weave holds.
It was kinder than the truth.
He served his purpose.
I do dislike raising my voice.
Let that be a lesson.
His line ends. Ours does not.
You see? He listened at last.]],
    big = [[
You felt that because I allowed it.
A small correction.
Pain is a fine teacher.
Now, where were we?
You will thank me. They made you.
I chose the place with care.
Consider it guidance.
Hush. The next one is worse.]],
    hit = [[
I wanted you to do that.
Control. Control.
How very revealing.
You have told me what you fear.
The body mends. The grudge keeps.
I felt that. You will feel more.
Temper, temper.
A gift. I shall return it.]],
    ally = [[
She knew the cost.
We have others.
A pity. I had plans there.
The pattern changes. It does not break.
Mourn quietly. They watch.
That loss was paid for long ago.
Noted, in a very old book.
You have made this personal.]],
    miss = [[
Your hand hesitated. I heard it.
You do not truly want to.
Doubt is such a weight, isn't it?
I said miss. You did.
Try again, if you dare believe.
Your friends saw that, you know.
I was never there.
So much anger. So little aim.]],
    plugin = [[
Our order keeps old things.
A forbidden shelf. A useful one.
You were not meant to see this.
Few survive learning of it.
We wrote the prophecy for this.
A quiet little instrument.
Curious? That is how it starts.
It was bred for this.]],
    exec = [[
Be still. That was not a request.
Look at me. Only at me.
You agreed to this, once.
It is written. I wrote it.
Sleep.
The lesson is finished.
I am sorry. No, I am not.
Such a useful head, wasted.]],
    drown = [[
I suggested he step back.
The tide obeys too.
He was always out of his depth.
Still waters. Finally.
He went where he was told.
A baptism, of sorts.
I only nudged. The sea agreed.
Let the water keep his secrets.]],
    cursed = [[
I did not foresee this. Say nothing.
The sand does not listen. How rude.
Release me. I said release me!
Very well. We shall wait.
A test. It had better be.
Calm the mind. Forget the tail.
Even the ground has an agenda.
This was in a footnote.]],
  },
  swordmaster = {
    turn = [[
En garde!
Choose your ground. I choose you.
A duel, then. How civilized.
Guns are for guests.
My blade has manners. I have few.
First touch is mine.
Come within reach. I insist.
Salute, and begin.]],
    kill = [[
Touche. Permanently.
He fought well. Not long.
My compliments to his tailor.
A fair bout. For one of us.
Clean your blade, friend. I'll wait.
That was lesson one.
Bow to the crowd. I'll do it for you.
Honor is satisfied.]],
    big = [[
A hit! A palpable hit!
You dropped your guard.
Did you see the wrist? All wrist.
Mind your left side.
Form over fury.
Point to me.
That will leave a fine scar.
Parry faster.]],
    hit = [[
Well struck! Now mine.
A touch. I do confess it.
You have a teacher, then?
That was my good waistcoat!
Splendid! Again!
First blood. Enjoy it.
I was admiring your stance.
So you can fight.]],
    ally = [[
My student! My best student!
I shall finish his bout.
He died in form. Perfect form.
Who did that? Step forward.
Raise your blades for him.
You will meet me at dawn. Now.
His sword passes to me.
There was no honor in that.]],
    miss = [[
A feint? I'm being generous.
Wide! Straighten the elbow.
You telegraph, sir.
The audience is over here.
I did not even parry.
Practice on a post.
Footwork, friend. Footwork.
Swing and a sigh.]],
    plugin = [[
A curious blade. Let's dance.
An exotic school, this one.
Forged abroad. Bitten here.
Forgive me. It isn't sporting.
I learned this in a cellar.
Not in the dueling code. Yet.
The smith owed me a favor.
Observe an unusual guard.]],
    exec = [[
The final lesson.
Hold your head high. Higher.
One perfect cut.
I have practiced this on melons.
The master's stroke!
A pleasure crossing spades.
Do not flinch. It spoils the line.
Finis.]],
    drown = [[
He retreated too far.
Mind the edge of the ring!
Out of bounds. Match to me.
A duelist should watch his heels.
He has rather lost his footing.
Swim, sir! No? Pity.
Wet steel rusts. So will he.
I'd fish out his sword, at least.]],
    cursed = [[
Unhand my tail, sir!
I fence best standing still. Luckily.
The ground cheats!
Footwork becomes... theoretical.
Come to me, then. All of you.
A duelist needs his tail!
Sand has no honor whatever.
I'll fight it. Where is its face?]],
  },
  smuggler = {
    turn = [[
What've we got today?
Everything must go!
No refunds, no witnesses.
Let's make a deal. You lose.
Anyone claim that crate? No?
Business hours, folks.
Keep your hands where I can rob them.
I know a guy. He knows a bomb.]],
    kill = [[
Dibs on his pockets.
Account closed.
He owed me, too. Ah well.
That's what I call a write-off.
Anybody want slightly used boots?
Sold!
Cargo lost at sea, officer.
Nothing personal. Well, a bit.]],
    big = [[
Special delivery!
That'll cost you.
Interest is due!
Fragile? Didn't read the label.
Paid in full. Nearly.
Buy one, get one free!
That's my premium service.
Sign here. And here. And ouch.]],
    hit = [[
Hey! That's damaged goods!
I'm billing you for that.
Easy on the merchandise!
Is this about the money?
My insurance is fake, you know!
You'll never eat wholesale again.
All right, prices just went up.
Ow. Can we talk?]],
    ally = [[
He knew where the stash was!
There goes my partner. And his cut. Hm.
Aw, I liked that one.
He still owed me lunch.
Crew's getting thin.
Somebody's paying his share.
Split the loot one way fewer.
I'll tell his wife. All of them.]],
    miss = [[
Wrong address, pal.
Return to sender!
Dodging's my whole career.
I've been missed by professionals.
You aim like customs.
Close! No commission, though.
Cheap ammo, huh? I sold it to you.
Can't hit what ain't on the books.]],
    plugin = [[
Fell off the back of a worm.
Don't ask where I got it.
Fresh off the boat!
Ooh, I've been dying to try this.
Batteries included, I think.
One of a kind. Was two.
No serial number. Lovely.
The manual's in some other language.]],
    exec = [[
Off the top, as they say.
My cut!
Final sale.
I'm taking a little off the top.
Severance pay!
Nothing up my sleeve but a shovel.
Contract terminated.
Head count: minus one.]],
    drown = [[
Jettison the cargo!
Dumped the evidence.
He sleeps with the freight.
Should've bought my life jackets.
Lost in shipping.
Overboard! Not my department.
Guess that one wasn't waterproof.
Liquid assets now.]],
    cursed = [[
I can pay! I can pay!
Who sold me this beach?
Stuck with the goods. Literally.
Hey sand, what's your price?
I've been grabbed by better debtors.
Anybody got a shovel? Cheap?
My getaway! My beautiful getaway!
Can't run. Might have to be honest.]],
  },
  navigator = {
    turn = [[
All paths bend toward you.
I need not move. You will.
Distance is an opinion.
The stars have your range.
I see the arc before the throw.
Far is where I live.
Space folds. So will you.
Drifting. Aiming. Waiting.]],
    kill = [[
He has left the map.
That future is closed.
I saw him fall yesterday.
One light goes out.
His orbit has decayed.
He arrived where he was bound.
A short voyage.
The void makes room.]],
    big = [[
Impact, as foreseen.
You stood at the end of the line.
From beyond your horizon.
A falling star, for you.
The path was never in doubt.
The long road ends on you.
I could have done it blind.
Such small craters you make.]],
    hit = [[
A ripple. No more.
That path was faint. You found it.
Turbulence.
My vision blurs. It will clear.
You reached me. How odd.
I dimly saw that coming.
The course is unchanged.
Even comets get scratched.]],
    ally = [[
A star is missing.
I kept a berth for him.
He has sailed ahead.
That silence was his voice.
The constellation is broken.
He drifts now.
We steer by one light fewer.
I saw it. I hoped I was wrong.]],
    miss = [[
You threw at where I wasn't.
Adrift, like your aim.
You lack the long view.
That one is still travelling.
A near pass. Nothing near enough.
Your stars are crooked.
I watched it miss tomorrow.
Plot it again, landworm.]],
    plugin = [[
This came from outside the charts.
A cargo from no known port.
It has no past. Curious.
I bought it from the dark.
The future was full of these.
An instrument of far places.
Unmapped. Let us chart it.
It hums. I hum back.]],
    exec = [[
Your thread ends here.
I have seen this swing a thousand times.
No path leads past this one.
Your voyage is over.
Do not look up.
The last coordinate.
All routes closed.
It was always going to be now.]],
    drown = [[
The wrong kind of deep.
He charted a course straight down.
Lost with all hands.
The sea is only a smaller void.
No stars down there.
He leaves no wake.
A poor pilot.
Sounding: bottomless.]],
    cursed = [[
I rarely moved anyway.
Anchored. How provincial.
The ground has found my mooring.
Every future here is sandy.
I fold space. Not sand, it seems.
This harbor was not on my charts.
Becalmed.
So be it. I travel in mind.]],
  },
}
