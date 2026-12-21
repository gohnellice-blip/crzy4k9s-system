// Crzy4k9s & Cats 2 - posts for the feed (blog / education)
// Pinned intro posts first (in "pinned" order: 1, 2, 3...), then newest first. Ellice sends the text in chat, Claude formats it here,
// and nothing shows until she approves the wording.
//
// Each post: title, date (year-month-day), tags, image (optional), imageAlt and body.
// image: the photo across the top of the post, e.g. "images/cat-blog.webp". Leave "" for the paw banner.
// pinned: 1, 2, 3... keeps a main/intro post at the top of Skin and Coat School in that order (Ellice, Dec 19).
//   New posts never need it: they go below the pinned ones, newest first. "low": true sends a post to the bottom.
// topics: ["matting", "haircuts"] puts the post on those shelves of the front page (keys are in TOPICS, at the end
//   of this file). Every new post needs at least one.
// imageFull: true shows the whole banner photo instead of a cropped strip (good for before-and-afters).
// In the body:
//   { h: "..." }                      a small heading
//   { p: "..." }                      a paragraph (can have one link: linkText + linkUrl)
//                                     or a link to another post: linkText + linkPost: "That post's exact title"
//   { list: ["...", "..."] }          a bullet list
//   { img: "images/...", alt: "...", caption: "..." } a photo inside the post (caption optional)
//
// DOGS / CATS / ALL: the same post can read differently on each side.
//   {pet} {pets} {Pet} {Pets}         become dog/dogs, cat/cats, or pet/pets
//   [[dog words|cat words|all words]]  picks the words for that side
//   only: ["dog","all"]                shows a block only on those sides ("dog", "cat", "all")
//   imageKind: "dog" | "cat" | "any"   what the banner photo shows (cat photos never show on DOGS, and so on)
//   imageCat / imageDog: { src, alt } a different banner photo for that side

const POSTS = [
  // Dec 21: batch 1, Puppies & Kittens 2, glands, teeth and round 2 gap posts (Ellice: "write them and publish them all").
  {
    "title": "Is this normal after grooming?",
    "topics": [
      "visit"
    ],
    "date": "2026-12-21",
    "tags": [
      "Dog Grooming",
      "Cat Grooming",
      "Informative"
    ],
    "body": [
      {
        "p": "Most pets go home from a groom happy, clean and a little sleepy."
      },
      {
        "p": "Sometimes they act a bit different for a day, and that can worry you. Here's what we see often, and when to call."
      },
      {
        "h": "Often normal"
      },
      {
        "list": [
          "Tired or extra sleepy. A groom is a busy few hours: new smells, handling, the bath and the dryer. A long nap afterwards is common.",
          "A cat who hides for a while. Cats like their own space and routine, and some want quiet time after a visit, especially after matting removal.",
          "Shaking the head. Ears can feel different after cleaning and drying near the ears. Shaking that settles is common.",
          "A scoot or two. Freshly trimmed or cleaned areas can feel strange."
        ]
      },
      {
        "p": "Text us if anything worries you, even if it seems small. We'd rather hear from you and help where we can than allow you to worry on your own!"
      },
      {
        "h": "Call your vet if you see"
      },
      {
        "list": [
          "scooting that keeps going, licking or chewing at the rear, or swelling there",
          "head shaking that doesn't settle, or a smell from the ears",
          "squinting, or an eye that looks sore (eyes are never something to wait on and one eye closed is a red flag)",
          "limping, bleeding, or anything that looks painful"
        ]
      },
      {
        "p": "At pickup, we tell you anything we noticed during the groom. We don't diagnose: we point you to your vet when something needs a closer look."
      }
    ],
    "imageDog": {
      "src": "images/d-red-bow.webp",
      "alt": "A cream curly dog in a red bow, relaxed after a groom"
    },
    "imageCat": {
      "src": "images/wecatwrappedup.webp",
      "alt": "A wet cat wrapped snugly in a towel after a bath"
    }
  },
  {
    "title": "How do I get my cat into the carrier without a fight?",
    "topics": [
      "visit"
    ],
    "date": "2026-12-21",
    "tags": [
      "Cat Grooming",
      "Informative"
    ],
    "body": [
      {
        "p": "For a lot of cat parents, the hardest part of a grooming visit is the five minutes before you leave the house - or the hours planning those 5 mins!"
      },
      {
        "p": "Most cats don't love travel, and a cat who's been chased into a carrier arrives stressed before we've even said hello. A few small changes at home can make visit day calmer for all. These tips come from the American Association of Feline Practitioners (catvets.com):"
      },
      {
        "list": [
          "Leave the carrier out all the time, in a room your cat already uses. It becomes furniture, not a warning.",
          "Make it nice inside: soft bedding and something that smells like you. Drop treats or a toy in now and then, and let your cat find them.",
          "Choose a carrier that opens from the top and the front. A top that comes off lets your cat sit in the bottom half while you put the lid back on.",
          "No chasing on visit day. Shut the doors to a small room with few hiding spots beforehand, move slowly, and use treats.",
          "Cover it and carry it level. A towel over the carrier blocks the view. Hold it from the bottom with both arms, not swinging by the handle.",
          "In the car, put the carrier on the floor behind a front seat, never loose in the car.",
          "Practise short drives that end with a treat at home, not always at an appointment."
        ]
      },
      {
        "p": "If your cat still panics despite practice, ask your vet whether something to help them stay calm before visits would be right for them."
      },
      {
        "p": "When you arrive, your cat goes to our cat grooming room: a safe, secure, enclosed space just for cats."
      }
    ],
    "image": "images/c-astronaut.webp",
    "imageAlt": "A fluffy cat sitting calmly in a bubble carrier",
    "imageKind": "cat"
  },
  {
    "title": "What happens at a visit, step by step",
    "topics": [
      "visit",
      "start"
    ],
    "date": "2026-12-21",
    "tags": [
      "Dog Grooming",
      "Cat Grooming",
      "Informative"
    ],
    "body": [
      {
        "p": "Knowing what happens behind the door makes drop-off easier."
      },
      {
        "p": "Here's a visit from start to finish."
      },
      {
        "h": "Before you come"
      },
      {
        "p": "Dogs: please let them see the grass. A short sniff around outside builds confidence and relieves stress. Sniffing is how our dogs gather information about their environments. Home and the usual walking routes are old news, and many dogs hold it, waiting for somewhere new.",
        "only": [
          "dog",
          "all"
        ]
      },
      {
        "p": "Medication: if a dose is due, follow your vet's instructions and please ensure we know if anything has changed."
      },
      {
        "h": "Arriving"
      },
      {
        "p": "Our door stays locked, even during open hours. Please ring the bell! We appreciate your patience with us as we may need a moment to reach the door. It keeps us and your pets safe, lets us give the pet on the table our full, uninterrupted attention."
      },
      {
        "h": "Why staying for your {pet}'s groom isn't ideal"
      },
      {
        "p": "Pets do better when their person isn't there. When you're nearby, they wonder why you aren't helping, especially if you're worried, and that worry feeds back to them."
      },
      {
        "p": "For short visits like Puppies & Kittens 2, nail trims and monthly short visits, you're welcome to wait in the front room, where you can see Ellice, ask questions and hear your pet.",
        "only": [
          "dog",
          "all"
        ]
      },
      {
        "p": "Cats are groomed in our cat grooming room, a safe, secure, enclosed space, so a viewing isn't possible for cats.",
        "only": [
          "cat",
          "all"
        ]
      },
      {
        "h": "While they're here"
      },
      {
        "p": "Most pets roam freely in the salon while they wait. We use kennels when needed for safety purposes."
      },
      {
        "p": "We have big comfy beds in the kennels, and many pets choose to hang out in there, along with other blankets, toys, treats (we always ask first!), and other small comforts."
      },
      {
        "h": "How long it takes"
      },
      {
        "p": "About an hour for cats and roughly 1.5 hours for small dogs. Large, complex or matted pets can take three hours or more. It's always an estimate: your pet sets the pace, and we never rush them."
      },
      {
        "h": "Pick-up"
      },
      {
        "p": "We text you when your {pet} is ready. Please plan to come within the hour. Anything that changes the plan, like matting that needs a different approach, we talk to you about first."
      }
    ],
    "image": "images/crzyselfie.webp",
    "imageAlt": "Shauntra and Ellice at the salon door",
    "imageKind": "any"
  },
  {
    "title": "I found a mat. What now?",
    "topics": [
      "matting"
    ],
    "date": "2026-12-21",
    "tags": [
      "Dog Grooming",
      "Cat Grooming",
      "Informative"
    ],
    "body": [
      {
        "p": "You're giving your {pet} a cuddle and find a tight clump of hair."
      },
      {
        "p": "First: don't panic, and please put the scissors down."
      },
      {
        "h": "Why we say no scissors"
      },
      {
        "p": "Mats often sit tight against the skin, so it's very hard to tell where hair ends and skin begins. One wiggle and the skin gets cut. We've seen owners take chunks out of their cats this way unfortunately."
      },
      {
        "h": "If you truly must cut"
      },
      {
        "list": [
          "Do it only during your vet's open hours, in case of an accident.",
          "Slide a comb between the mat and the skin, and cut only above the comb.",
          "Never pull the mat upward to cut under it. That lifts the skin too, and skin can be cut by mistake."
        ]
      },
      {
        "h": "Sometimes cutting isn't needed at all"
      },
      {
        "p": "Some coats, like double coats and coats that can be hand stripped, are better combed out than cut. Cutting them can leave the coat worse than before by perpetuating a cycle of coat damage."
      },
      {
        "h": "The most common home mistake"
      },
      {
        "p": "Brushing only the top. The coat looks smooth while mats keep building underneath, close to the skin. Combing has to reach the skin. I often hear pets tolerate a bristle, slicker, or pin brush and this is explained simply by the fact those skip right over the matting and tangles - very forgiving, whereas a comb catches it and pulls - no forgiveness."
      },
      {
        "h": "When to bring them in"
      },
      {
        "p": "If there's more than a spot or two, or a mat won't come out easily, book a visit. We'll look at the coat with you and explain the options. Sometimes that means taking the coat shorter, when combing out would be more than is reasonable for your {pet} to tolerate. We always talk to you before any change to the plan."
      },
      {
        "p": "The best fix is not needing one. A {pet} on the right grooming schedule shouldn't need you to do much at home unless you want to."
      },
      {
        "p": "Read more in Matting isn't a length problem.",
        "linkText": "Matting isn't a length problem",
        "linkPost": "Matting isn't a length problem"
      }
    ],
    "imageDog": {
      "src": "images/d-mattingpile.webp",
      "alt": "A small dog on the table beside a pile of brushed-out matting"
    },
    "imageCat": {
      "src": "images/cathair2.webp",
      "alt": "A long-haired cat beside a pile of brushed-out matted fur"
    }
  },
  {
    "title": "Can I trim my {pet}'s nails at home?",
    "topics": [
      "nails"
    ],
    "date": "2026-12-21",
    "tags": [
      "Dog Grooming",
      "Cat Grooming",
      "Informative"
    ],
    "body": [
      {
        "p": "Focus on gentle paw handling with treats before you trim at all. Touch one toe, treat, and stop. Do it every other day. Choose a calm moment, after play, away from windows and other pets."
      },
      {
        "p": "The goal: touching your {pet}'s toes, tools and all, becomes boring and commonplace to them. Perhaps even a fun way to get snacks!"
      },
      {
        "p": "Include your tools in the dry practice runs! Especially if opting for a dremel."
      },
      {
        "h": "When you're ready"
      },
      {
        "list": [
          "Use clippers made for pets, not human nail clippers. Replace them when they go dull. If using a dremel remember it will get hot. Short, slow taps.",
          "Have treats ready, plus styptic powder in case a nail bleeds and don't panic!",
          "Find the quick: the soft part inside the nail with nerves and blood vessels. In dark nails it appears as a black dot. Easier said than done, I know - when in doubt, only trim a little.",
          "Do one or two nails, then stop on a good note. Some pets do best with one paw a session."
        ]
      },
      {
        "h": "If your pet resists"
      },
      {
        "p": "Don't pinch or pull the paw. Make the hold shorter, even one second, with a treat after each step. Never trim when either of you is upset. If it's still a struggle, let us do it."
      },
      {
        "p": "Long nails hurt, and regular trims keep them comfortable. Read more in Long nails hurt.",
        "linkText": "Long nails hurt",
        "linkPost": "Long nails hurt"
      }
    ],
    "imageDog": {
      "src": "images/dognails.webp",
      "alt": "Close-ups of a dog's paw pads and nails being handled"
    },
    "imageCat": {
      "src": "images/catnails.webp",
      "alt": "Close-ups of a cat's paw and nails being handled"
    }
  },
  {
    "title": "Winter paws and summer sap",
    "topics": [
      "itchy"
    ],
    "date": "2026-12-21",
    "tags": [
      "Dog Grooming",
      "Cat Grooming",
      "Informative"
    ],
    "body": [
      {
        "p": "Paws take a beating in Ontario, and the problems change with the seasons."
      },
      {
        "h": "Winter: dry, cracked and sore"
      },
      {
        "p": "Cold air, salt and dry indoor heat leave paws dry, sore and cracked, and they need protection."
      },
      {
        "list": [
          "Our nose and paw balm is deeply nourishing. It isn't a barrier against salt, though: it helps the skin stay healthy enough to protect itself.",
          "For salt, a wax balm is better, applied before walks.",
          "Boots work best, if your {pet} will wear them."
        ]
      },
      {
        "h": "Summer: watch for sap"
      },
      {
        "p": "Tree sap is a big problem in summer. The hotter it gets, the more the sap spreads. Against the skin, it can irritate and even burn. Some sap is also harmful if licked off, so get it out quickly: it only gets harder over time."
      },
      {
        "p": "The Ontario SPCA suggests working a little olive oil or mineral oil into the sap, letting it sit a few minutes, then easing it out with your fingers and a wide-toothed comb before washing with a pet shampoo. Use only things that are safe if licked. If it won't come out, leave it for us rather than cutting it."
      },
      {
        "p": "Call your vet if the skin looks red or sore, or your {pet} seems unwell after licking sap."
      }
    ]
  },
  {
    "title": "Puppies & Kittens 2: why we start early",
    "topics": [
      "life",
      "visit"
    ],
    "date": "2026-12-21",
    "tags": [
      "Dog Grooming",
      "Cat Grooming",
      "Informative"
    ],
    "body": [
      {
        "p": "The first visits matter more than the haircut."
      },
      {
        "p": "A puppy or kitten who learns early that grooming is safe is easier to care for for the rest of their life, and a lot happier about it."
      },
      {
        "h": "Why we do it"
      },
      {
        "p": "Think about a groom from your {pet}'s side. Someone much bigger and stronger, who doesn't speak their language, lifts them onto a table, holds them in place and starts using tools on them. They don't know why. Nails, ears, eyes, paws, faces and bottoms all get handled, and the dryer is loud. For some {pets}, that's physically demanding and emotionally draining."
      },
      {
        "p": "Grooming asks a lot of trust. Trust is built in small steps, and it's built with practice. When visits happen often, and start young, grooming becomes a normal part of life instead of a big, scary, uncomfortable event."
      },
      {
        "p": "It's also why we don't wait until there's a problem. A {pet} whose first real groom is a matted coat that has to be shaved off can be left feeling off for days, sometimes weeks. That's a hard way to meet grooming."
      },
      {
        "p": "Young {pets} are learning what's normal. Gentle, positive experiences with new people, sounds and handling while they're young help shape how they cope with new things later. Every {pet} develops at their own pace, but the earlier those experiences start, the better."
      },
      {
        "p": "Coat matters too. Between about 6 months and 1 year, many puppies start changing from their puppy coat to their adult coat, and it brings a LOT of knots and tangles. Read more in Puppy coat to adult coat: why we wait.",
        "linkText": "Puppy coat to adult coat: why we wait",
        "linkPost": "Puppy coat to adult coat: why we wait",
        "only": [
          "dog",
          "all"
        ]
      },
      {
        "h": "What we recommend"
      },
      {
        "p": "The ideal start is around 3 months or when your vet says it's safe, once your {pet} has had their first set of vaccines or is fully vaccinated: a short, complimentary visit before 5 months, then their first full service groom, with a bath at 6 months."
      },
      {
        "p": "Starting a little later? Your {pet} still benefits from short intro visits. From 6 to 8 months, we offer our monthly Everything but the Bath visits, every 4 weeks, for the cost of a nail trim: starting at {price:Puppies & Kittens 2, up to 8 months} plus HST. It's priced that way on purpose, to encourage those intro visits before a full service groom to help your pet succeed."
      },
      {
        "p": "Why not go straight to a full service groom? A full service can take 2 to 3 hours. That's a lot to ask of a young {pet} who's never been groomed before. It's like diving into the deep end before learning to swim."
      },
      {
        "p": "Large breeds especially: a bath and dry alone can take a large dog about 1.5 hours. We do a thorough bath!",
        "only": [
          "dog",
          "all"
        ]
      },
      {
        "p": "After 8 months, your {pet} moves to our adult services."
      },
      {
        "h": "What's included"
      },
      {
        "p": "Up to 5 months (complimentary): a meet and greet, nail trim, eye and ear cleaning, about 10 minutes of brushing and combing, eye tidy, sanitary trim, and more based on their needs."
      },
      {
        "p": "6 to 8 months (monthly Everything but the Bath, every 4 weeks): nail trim, eye and ear cleaning, brushing and combing, plus eye lubrication, eye trim, sanitary trim, paw tidy and small area matting removal when needed. No bath."
      },
      {
        "h": "What to expect"
      },
      {
        "p": "It's one-on-one, and your {pet} sets the pace. Visits are short. We take breaks when they need one, and we always try to end on a good moment, even if that means doing a little less this time. We'll tell you how it went, what they loved, and anything they found tricky. This is a great opportunity to stay and watch (kittens aren't groomed in view as they are in the cat room!) some grooming, ask any questions or concerns you may have, and ask us for grooming tips!"
      },
      {
        "h": "How to prepare"
      },
      {
        "list": [
          "Get them used to short car rides.",
          "Tell us anything they're unsure of: a sound, a spot they don't like touched, a bad experience.",
          "Bring treats from home if you like, especially if your {pet} is on a strict diet or has favourite treats."
        ]
      },
      {
        "p": "A walk and a potty break before you come in helps, too.",
        "only": [
          "dog",
          "all"
        ]
      },
      {
        "p": "Leave the carrier out at home with a cozy blanket so it's familiar.",
        "only": [
          "cat",
          "all"
        ]
      },
      {
        "h": "What we need to book"
      },
      {
        "p": "Your vet clinic and confirmation of their first set of vaccines. Rabies vaccination is required for every {pet} we see once they're old enough: once your {pet} reaches 4 months, we'll need their rabies record to keep booking, and we'll ask you for it."
      }
    ],
    "imageDog": {
      "src": "images/cutepuppostgroom.webp",
      "alt": "A young red poodle in a Crzy4k9s & Cats 2 bandana after a visit"
    },
    "imageCat": {
      "src": "images/b-shauntrakitten.webp",
      "alt": "Shauntra face to face with a young long-haired cat on the table"
    }
  },
  {
    "title": "Why we don't express anal glands",
    "topics": [
      "visit"
    ],
    "date": "2026-12-21",
    "tags": [
      "Dog Grooming",
      "Cat Grooming",
      "Informative"
    ],
    "body": [
      {
        "p": "Anal gland expression is one of the most common add-ons in grooming."
      },
      {
        "p": "We don't offer it, as part of a groom or as an add-on, and here's why."
      },
      {
        "h": "What anal glands are"
      },
      {
        "p": "Anal glands (anal sacs) are two small sacs on either side of the anus. They hold a strong-smelling fluid, and in dogs and cats alike they normally empty on their own when your {pet} has a bowel movement (Cornell; VCA)."
      },
      {
        "p": "Anal gland problems are much less common in cats than in dogs (MSD Veterinary Manual).",
        "only": [
          "cat",
          "all"
        ]
      },
      {
        "h": "Why it's not something we offer"
      },
      {
        "p": "Anal glands are inside the body, and the inside of the body is not our territory. Groomers can only express them from the outside, by squeezing. From there, we can't confirm the sacs have been fully emptied, and we can't feel whether something else is going on."
      },
      {
        "p": "A {pet} whose glands empty normally doesn't need them expressed. Vets don't all agree on whether routine expression does harm: some advise against it, because squeezing glands that don't need it may cause inflammation."
      },
      {
        "p": "Either way, we don't do it. If there's an issue, your vet should be the one to see it and address it."
      },
      {
        "h": "When to call your vet"
      },
      {
        "p": "Scooting, licking or biting at the area, or trouble or discomfort going to the bathroom can all be reasons to see your vet. These signs have many possible causes, so your vet is the right person to look. If we notice anything during a groom, we'll tell you."
      },
      {
        "p": "These practices are so common that they're accepted as okay. We disagree. Your {pet} deserves care from the right person for the job."
      }
    ]
  },
  {
    "title": "Why we don't brush teeth",
    "topics": [
      "nails"
    ],
    "date": "2026-12-21",
    "tags": [
      "Dog Grooming",
      "Cat Grooming",
      "Informative"
    ],
    "body": [
      {
        "p": "Teeth brushing is offered at a lot of grooming salons."
      },
      {
        "p": "We don't offer it, as part of a groom or as an add-on, and it's not because teeth don't matter. They matter a lot."
      },
      {
        "h": "Brushing works because it's daily"
      },
      {
        "p": "Plaque starts forming within hours of a meal, and within about a day it starts to harden into tartar. Once it's tartar, a toothbrush can't remove it: only a dental cleaning under anesthesia can. That's why vets recommend brushing every day. A brush every 4 to 6 weeks at the groomer can't keep up, and it can give the impression that teeth are looked after when they aren't."
      },
      {
        "h": "Brushing an unhealthy mouth can do harm"
      },
      {
        "p": "{Pets} are very good at hiding pain, and mouth pain most of all. They keep eating, playing and greeting you at the door, so a {pet} can live with a sore mouth every day without anyone knowing."
      },
      {
        "p": "Without a vet exam and x-rays, no one can see a cracked tooth, sore gums or what's happening below the gum line. Brushing a sore mouth hurts, and it can make things worse. A {pet} who learns that a toothbrush hurts won't let you brush at home."
      },
      {
        "h": "What we recommend instead"
      },
      {
        "list": [
          "Ask your vet to check your {pet}'s mouth before you start brushing.",
          "Brush at home, daily if you can, with a toothpaste made for {pets}.",
          "Start young, with short, happy sessions.",
          "Bad breath that doesn't go away is a reason to see your vet."
        ]
      },
      {
        "p": "Our Breath Spray add-on is made for dogs. It freshens breath and contains enzymes. It's a nice extra between brushings, not a replacement for brushing or for your vet.",
        "only": [
          "dog",
          "all"
        ]
      },
      {
        "p": "Read more in Cosmetic teeth cleaning for {pets}: is it safe?",
        "linkText": "Cosmetic teeth cleaning for {pets}: is it safe?",
        "linkPost": "Cosmetic teeth cleaning for {pets}: is it safe?"
      }
    ],
    "imageDog": {
      "src": "images/d-teeth.webp",
      "alt": "Ellice with a happy dog showing its tongue and teeth"
    },
    "imageCat": {
      "src": "images/c-teeth.webp",
      "alt": "A grey long-haired cat close up, mouth closed"
    }
  },
  {
    "title": "Should my {pet} be groomed in winter?",
    "topics": [
      "matting",
      "haircuts"
    ],
    "date": "2026-12-21",
    "tags": [
      "Dog Grooming",
      "Cat Grooming",
      "Informative"
    ],
    "body": [
      {
        "p": "Yes!"
      },
      {
        "p": "A lot of people let the coat grow over winter to keep their {pet} warm. A coat only keeps them warm when it's in good shape. Matted hair holds snow, wet and dirt against the skin, and it insulates poorly."
      },
      {
        "p": "Wet snowy walks, dry indoor heat, and winter coats or sweaters rubbing on the hair can all make mats form faster in winter.",
        "only": [
          "dog",
          "all"
        ]
      },
      {
        "h": "What helps"
      },
      {
        "list": [
          "Keep up with regular visits, so the coat stays clean, mat-free and able to do its job.",
          "Dry your {pet} well after wet walks, right down to the skin if possible. What we can't reasonably keep wet, we keep greasy.",
          "Check for mats where coats, harnesses and collars rub.",
          "Protect paws from salt and dry air."
        ]
      },
      {
        "p": "You don't need to shave or cut short for winter, or leave the coat long and tangled either. A well-kept coat at its natural length is the warmest coat."
      },
      {
        "p": "Read more in Winter paws and summer sap.",
        "linkText": "Winter paws and summer sap",
        "linkPost": "Winter paws and summer sap"
      }
    ],
    "imageDog": {
      "src": "images/d-holiday-bowtie.webp",
      "alt": "A long-coated sable dog in a Merry Christmas bow tie"
    },
    "imageCat": {
      "src": "images/c-grammy-santa.webp",
      "alt": "Grammy, a grey long-haired cat, posing beside Santa"
    }
  },
  {
    "title": "My older cat has a greasy, matted back",
    "topics": [
      "life",
      "matting"
    ],
    "date": "2026-12-21",
    "tags": [
      "Cat Grooming",
      "Informative"
    ],
    "body": [
      {
        "p": "This is one of the most common things we see in older and heavier cats."
      },
      {
        "p": "Cats 'groom themselves' by reaching every part of their body. When stiff joints or extra weight make that hard, the lower back and the base of the tail are the first places they stop reaching. Older cats also tend to make more skin oil, so the coat there gets greasy, clumps and mats, even on short-haired cats."
      },
      {
        "h": "How we help"
      },
      {
        "p": "Shauntra gently removes the greasy build-up and matting and gets the skin clean and comfortable again. Regular visits keep it from building back up, and senior cats get lots of breaks and go at their own pace."
      },
      {
        "p": "Please don't try to brush out or cut these mats at home. Older skin is thin and delicate and tears easily."
      },
      {
        "h": "Your vet first"
      },
      {
        "p": "A cat who stops grooming has a reason. Stiffness, pain, weight and some health conditions can all be behind it, so it's worth a vet check to find out why."
      },
      {
        "p": "Read more in \"But they seem fine\": how {pets} hide pain.",
        "linkText": "\"But they seem fine\": how {pets} hide pain",
        "linkPost": "\"But they seem fine\": how {pets} hide pain"
      }
    ]
  },
  {
    "title": "Which brush should I buy?",
    "topics": [
      "matting",
      "products"
    ],
    "date": "2026-12-21",
    "tags": [
      "Dog Grooming",
      "Cat Grooming",
      "Informative"
    ],
    "body": [
      {
        "p": "If you buy one tool, buy a good comb."
      },
      {
        "p": "A comb is the gold standard. Brushes are great at smoothing the top of the coat, which is exactly the problem: the coat looks done while mats keep building underneath, close to the skin."
      },
      {
        "p": "A comb tells you the truth. If it glides from the skin to the tips, the coat is clear. If it catches, you've found a tangle before it becomes a mat."
      },
      {
        "h": "How to use it"
      },
      {
        "list": [
          "Work in small sections, holding the hair up and combing from the skin outward.",
          "Go gently: if it catches, hold the hair close to the skin so you're not pulling on it.",
          "Pay extra attention to behind the ears, armpits, belly, the back of the legs and under the tail.",
          "If you find a mat, don't cut it. Read I found a mat. What now? first."
        ]
      },
      {
        "p": "Not sure which comb suits your {pet}'s coat? Ask us at your next visit."
      },
      {
        "p": "Read more in I found a mat. What now?",
        "linkText": "I found a mat. What now?",
        "linkPost": "I found a mat. What now?"
      }
    ]
  },
  {
    "title": "How to choose a groomer for your {pet}",
    "topics": [
      "visit",
      "start"
    ],
    "date": "2026-12-21",
    "tags": [
      "Dog Grooming",
      "Cat Grooming",
      "Informative"
    ],
    "body": [
      {
        "p": "You're trusting someone with a family member, so it's worth asking a few questions first."
      },
      {
        "h": "Questions worth asking any groomer"
      },
      {
        "list": [
          "Who will be handling my {pet}, and what training do they have?",
          "Will my {pet} be groomed one-on-one, or alongside other pets?",
          "How do you dry pets, and is anyone with them the whole time?",
          "What happens if my {pet} gets stressed? Do you take breaks, or stop?",
          "What do you do if you find matting, a lump or a sore?",
          "What products do you use, and why?",
          "Do you ask about vaccines and health before booking?"
        ]
      },
      {
        "p": "A good groomer will be happy to answer all of these, and to tell you honestly when something is outside their job and needs your vet."
      },
      {
        "h": "How we answer them"
      },
      {
        "p": "Every visit here is one-on-one. Ellice focuses on dogs and Shauntra grooms cats. Dryers are never left running on an unattended pet, we hand-dry most pets, we take breaks and stop if a pet is too stressed, and we tell you everything we noticed. Our approach is rooted in skin and coat science, and Ellice holds the Iv San Bernard Pet Skin Academy Skin and Coat Science certification."
      },
      {
        "p": "Read more in Our philosophy: do no harm, pets are family.",
        "linkText": "Our philosophy: do no harm, pets are family",
        "linkPost": "Our philosophy: do no harm, pets are family"
      }
    ],
    "image": "images/b-selfie.webp",
    "imageAlt": "Shauntra and Ellice at the salon door",
    "imageKind": "any"
  },
  {
    "title": "Are any dogs hypoallergenic?",
    "topics": [
      "science"
    ],
    "date": "2026-12-21",
    "tags": [
      "Dog Grooming",
      "Informative"
    ],
    "body": [
      {
        "p": "Yes... and no. It's complicated!"
      },
      {
        "p": "Many dogs, like poodles and doodles, are called \"hypoallergenic\" because they shed less. This does by definition make them hypoallergenic as they are *less likely* to induce an allergenic response. Though dog allergies aren't caused by hair itself. They come mostly from proteins in dander (tiny skin flakes) and saliva, and every dog makes those."
      },
      {
        "p": "A 2012 study measured the main dog allergen in coats and homes. Some low-shedding breeds had some of the highest levels in their coats, and homes with \"hypoallergenic\" breeds had no less allergen in the air than other homes (Vredegoor et al., 2012, as summarized by the American Kennel Club)."
      },
      {
        "h": "What this means for you"
      },
      {
        "list": [
          "If someone in your home has allergies, spend time with the dog before you commit, and talk to your doctor.",
          "Regular bathing and grooming help keep the coat and skin clean, but they don't make any dog allergy-free.",
          "Low-shedding coats need more grooming, not less: the loose hair stays in the coat and mats."
        ]
      },
      {
        "p": "Read more in Doodles and curly coats: why they mat so fast.",
        "linkText": "Doodles and curly coats: why they mat so fast",
        "linkPost": "Doodles and curly coats: why they mat so fast"
      }
    ],
    "image": "images/d-redpoodle.webp",
    "imageAlt": "A red poodle after a groom",
    "imageKind": "dog"
  },
  {
    "title": "Dandruff and flaky skin",
    "topics": [
      "itchy",
      "science"
    ],
    "date": "2026-12-21",
    "tags": [
      "Dog Grooming",
      "Cat Grooming",
      "Informative"
    ],
    "body": [
      {
        "p": "White flakes in the coat are common, and they're a sign the skin isn't at its best."
      },
      {
        "p": "Dry indoor air in winter, bathing too often or with harsh products, and a coat that isn't rinsed or dried fully can all leave skin dry and flaky. So can things only your vet can sort out, like allergies, parasites or other health problems."
      },
      {
        "p": "Dry skin is the most commonly blamed, yet in my experience it's the least common culprit. If one bath clears it and the skin is hydrated, but the flakes come back quickly, it's more likely dandruff, which is often linked to an overgrowth of yeast (a fungus) on the skin. That's why it comes back so quickly: it's growing. Your vet can confirm what's going on."
      },
      {
        "h": "What grooming can do"
      },
      {
        "p": "We use gentle, appropriate products chosen for your {pet}'s skin, rinse thoroughly, and dry completely. We look at the skin at every visit and tell you what we see."
      },
      {
        "h": "Your vet first if"
      },
      {
        "list": [
          "the flakes keep coming back, or get worse",
          "the skin is red, itchy, scabby or smells",
          "there's hair loss, or your {pet} is scratching a lot"
        ]
      },
      {
        "p": "Read more in Skin changes we watch for.",
        "linkText": "Skin changes we watch for",
        "linkPost": "Skin changes we watch for"
      }
    ]
  },
  {
    "title": "Do cats need baths?",
    "topics": [
      "bathing"
    ],
    "date": "2026-12-21",
    "tags": [
      "Cat Grooming",
      "Informative"
    ],
    "body": [
      {
        "p": "Not every cat, not all the time, but many cats greatly benefit from them."
      },
      {
        "p": "Cats are self-groomers, yes, but they don't do it well. It works very differently than I think most of us imagine. In the wild, it really works! Their saliva has properties that actually lift dirt debris and 'disinfect'. For our pets with thick, cottony coats, less so. Long-haired cats, older cats, heavier cats, hairless cats and cats with skin that gets greasy often need help keeping skin and coat clean and comfortable."
      },
      {
        "p": "A bath also lets us take out loose undercoat, clear oil and build-up, and get the coat clean right down to the skin, which makes it much harder for mats to form."
      },
      {
        "p": "Shauntra combs cats thoroughly before and after their bath, and grooms every cat in our cat grooming room, one-on-one, at the cat's pace, and mostly hand-dries them."
      },
      {
        "p": "Read more in Hairless cats aren't easier.",
        "linkText": "Hairless cats aren't easier",
        "linkPost": "Hairless cats aren't easier"
      }
    ],
    "image": "images/c-bathhands.webp",
    "imageAlt": "A wet cat being gently held during the bath",
    "imageKind": "cat"
  },
  {
    "title": "My dog rolled in something gross",
    "topics": [
      "bathing"
    ],
    "date": "2026-12-21",
    "tags": [
      "Dog Grooming",
      "Informative"
    ],
    "body": [
      {
        "p": "Mud, poop, something dead: some dogs find it irresistible."
      },
      {
        "p": "Here's what to do at home."
      },
      {
        "list": [
          "Wipe off as much as you can with paper towels or an old towel before any water.",
          "Bathe with a dog shampoo, working it right down to the skin, and rinse very well.",
          "Condition them well also! Trust me, it's worth the extra step and you don't have to worry about rinsing overly well. It helps lift dirt/oil and protects from future messes.",
          "Dry completely, right down to the skin.",
          "Check ears, face and paws, and wipe them gently."
        ]
      },
      {
        "p": "Rolled in skunk? That's different. See Skunk SOS. And if we can smell skunk when your dog arrives, we have to decline the visit, out of respect for the tenants who live above us."
      },
      {
        "p": "Call your vet if your dog ate some of what they rolled in, or the skin looks red or sore afterwards."
      },
      {
        "p": "Read more in Skunk SOS: what to do when your {pet} gets sprayed.",
        "linkText": "Skunk SOS: what to do when your {pet} gets sprayed",
        "linkPost": "Skunk SOS: what to do when your {pet} gets sprayed"
      }
    ]
  },
  {
    "title": "Dewclaws and curled nails",
    "topics": [
      "nails"
    ],
    "date": "2026-12-21",
    "tags": [
      "Dog Grooming",
      "Cat Grooming",
      "Informative"
    ],
    "body": [
      {
        "p": "Dewclaws are the nails higher up on the inside of the leg."
      },
      {
        "p": "They don't touch the ground, so they don't wear down on walks. They're easy to forget, and left too long they can curl around in a circle and grow toward the pad or the skin. Older and less active {pets} can get long, curled nails on their other toes too."
      },
      {
        "p": "When we trim nails, we always include the dewclaws."
      },
      {
        "h": "Your vet first if"
      },
      {
        "list": [
          "a nail has grown into the pad or skin",
          "the toe is red, swollen, wet or sore",
          "a nail is torn or bleeding"
        ]
      },
      {
        "p": "Read more in Long nails hurt.",
        "linkText": "Long nails hurt",
        "linkPost": "Long nails hurt"
      }
    ],
    "imageDog": {
      "src": "images/dognails.webp",
      "alt": "Close-ups of a dog's paw pads and nails being handled"
    }
  },
  {
    "title": "Why does my {pet} smell bad soon after a groom?",
    "topics": [
      "visit"
    ],
    "date": "2026-12-21",
    "tags": [
      "Dog Grooming",
      "Cat Grooming",
      "Informative"
    ],
    "body": [
      {
        "p": "A fresh, clean {pet} that smells again within a day or two is a clue, not a grooming problem."
      },
      {
        "p": "A bath cleans the skin and coat. When a smell comes back quickly, it usually comes from somewhere else: the ears, the mouth, the rear end, or the skin itself."
      },
      {
        "h": "Your vet first if the smell is coming from"
      },
      {
        "list": [
          "the ears, especially with head shaking or scratching",
          "the mouth or breath",
          "the rear end, with scooting or licking",
          "one spot on the skin, or skin that looks greasy, red or flaky or a general area of your pet that smells different or 'off'"
        ]
      },
      {
        "p": "We'll tell you if we notice a smell like this during a groom, so you can check it with your vet."
      },
      {
        "p": "Read more in Ears: what we check, and when to see the vet.",
        "linkText": "Ears: what we check, and when to see the vet",
        "linkPost": "Ears: what we check, and when to see the vet"
      }
    ],
    "imageDog": {
      "src": "images/d-drying.webp",
      "alt": "A fluffy dog resting on the table during drying"
    },
    "imageCat": {
      "src": "images/wecatwrappedup.webp",
      "alt": "A wet cat wrapped snugly in a towel after a bath"
    }
  },
  {
    "title": "Tear stains",
    "topics": [
      "nails"
    ],
    "date": "2026-12-21",
    "tags": [
      "Dog Grooming",
      "Cat Grooming",
      "Informative"
    ],
    "body": [
      {
        "p": "That reddish-brown streak under the eyes is one of the most common things we're asked about, especially on white and light-coated {pets}."
      },
      {
        "h": "Where the colour comes from"
      },
      {
        "p": "The colour comes from porphyrins. These are iron-containing pigments the body makes when it breaks down old red blood cells. They leave the body in tears and saliva, and when either sits on light hair, the hair slowly turns a reddish, orange-brown colour (AKC; PetMD)."
      },
      {
        "p": "That's why staining doesn't only show up under the eyes. We often see paws stained the same orange-brown, from sweaty paws or a {pet} who licks their paws a lot. Saliva stains the hair the same way tears do."
      },
      {
        "h": "Is it harmful?"
      },
      {
        "p": "Staining on its own is a cosmetic issue. But if the eyes weep enough to leave buildup, that buildup can trap moisture against the skin and leave it raw and irritated underneath. Hair that stays damp can also start to smell."
      },
      {
        "p": "Staining doesn't always mean there's a problem, but it can be a clue. See your vet if you notice:"
      },
      {
        "list": [
          "a sudden increase in tearing",
          "red, swollen or sore-looking eyes, or squinting",
          "thick or coloured discharge",
          "your {pet} rubbing or pawing at their face",
          "red, raw or smelly skin under the stain",
          "constant paw licking"
        ]
      },
      {
        "h": "Keeping the face clean at home"
      },
      {
        "p": "For {pets} who need it, a quick daily clean makes a big difference:"
      },
      {
        "list": [
          "Soak a cotton ball in warm water, or use an eye cleaner made for pets, and hold it on any hard buildup to soften it.",
          "Use a flea comb (the teeth are very close together) to gently lift out the softened gunk.",
          "Repeat until clean, then dry the area well.",
          "Keep the comb well away from the eye itself."
        ]
      },
      {
        "h": "What families try"
      },
      {
        "p": "There's no one easy fix. Some families tell us that small changes helped, like filtered water, preservative-free food, or adding blueberries. One of our clients, an all-white Maltese, cleared up beautifully after his mom started adding blueberries to his diet. This is anecdotal, not proven, but these changes are harmless to try if it's only staining. Talk to your vet before you make any big change to your {pet}'s diet."
      },
      {
        "h": "What we do"
      },
      {
        "p": "At every visit we gently clean the face, comb out buildup, and tell you if anything around the eyes looks different. We never treat the eyes themselves. That's always a job for your vet."
      },
      {
        "p": "Read more in Your {pet}'s eyes: when to see the vet first.",
        "linkText": "Your {pet}'s eyes: when to see the vet first",
        "linkPost": "Your {pet}'s eyes: when to see the vet first"
      }
    ]
  },
  // Dec 21: gap list posts (Ellice: "write these up, get em live"). Drafts: /mnt/project-files/drafts/gap_posts_batch2_2026-12-21.md + tick_removal_post_draft_2026-12-21.md
  {
    "title": "How to help an overheating {pet}: know the signs",
    "topics": [
      "haircuts",
      "visit"
    ],
    "date": "2026-12-20",
    "tags": [
      "Dog Grooming",
      "Cat Grooming",
      "Informative"
    ],
    "body": [
      {
        "p": "Summer is hard on fur-covered animals."
      },
      {
        "p": "We humans forget how SUPERB we are at cooling ourselves: we sweat, an evolutionary super power for temperature regulation. Most {pets} can't cool themselves nearly as well, and without a cool place, cool water or shade, they can overheat quickly."
      },
      {
        "h": "A well-kept coat is the best defense"
      },
      {
        "p": "Too much undercoat and matting trap heat, and that can make a {pet} overheat quickly. Shaving the coat off doesn't solve that problem; it only exposes them further. The problem is the extra undercoat or the matting, not the coat itself. Removing the hair also removes their insulation which helps to keep themselves warm, or cool."
      },
      {
        "p": "Regular grooming that takes out the loose undercoat and keeps mats away is what helps. A {pet} with very little coat needs watching too: keep them out of long stretches of direct sun."
      },
      {
        "p": "Read more in What a haircut does to the top coat.",
        "linkText": "What a haircut does to the top coat",
        "linkPost": "What a haircut does to the top coat"
      },
      {
        "h": "Tips for keeping cool"
      },
      {
        "p": "Shorten walks. Pavement and asphalt get HOT. Anything over 20°C calls for some caution, especially in direct sun or on pavement.",
        "only": [
          "dog",
          "all"
        ]
      },
      {
        "p": "Never leave pets outside or in a vehicle unattended."
      },
      {
        "p": "Know your {pet}. Every pet is different, but some are more likely to overheat. Flat-faced (brachycephalic) breeds and breeds with thick, dense coats are at higher risk."
      },
      {
        "p": "Shade and water. Always make sure your {pet} has cool water and a shady or cool place to rest. Frozen treats and ice cubes are great ways to beat the heat."
      },
      {
        "p": "A doggy pool is a great way to cool off, too.",
        "only": [
          "dog",
          "all"
        ]
      },
      {
        "h": "How to help an overheating pet"
      },
      {
        "p": "Know the signs and act fast: frantic panting, a lot of drooling, and bright red skin and gums. Get them out of the heat and into a cool place right away."
      },
      {
        "p": "Cool first, then call the vet. Pour or sponge cool water over their body, or let them stand or lie in cool water, keeping their head well above the water. Keep cooling while someone calls your vet or the emergency vet, and keep cooling on the way there. Wet towels help less than water poured over them, so if you use towels, keep re-wetting them and don't leave them lying on top."
      },
      {
        "p": "You may have heard \"never use cold water, it causes shock.\" We used to say it! However vets have updated that advice: a 2023 Royal Veterinary College study found the warning is largely unsupported, and their message now is \"cool first, transport second.\""
      },
      {
        "p": "Offer cool water to drink if they want it, but don't force it. Watch closely: panting and drooling should start to slow down as they cool."
      },
      {
        "p": "Call your vet if the signs aren't easing. A tongue that is blue, purple or grey is an emergency: go now."
      }
    ],
    "image": "images/d-kennel-toy.webp",
    "imageAlt": "A brindle dog resting on a cushion with a plush toy",
    "imageKind": "dog"
  },
  {
    "title": "How to remove a tick from your {pet}",
    "topics": [
      "itchy"
    ],
    "date": "2026-12-20",
    "tags": [
      "Dog Grooming",
      "Cat Grooming",
      "Informative"
    ],
    "body": [
      {
        "p": "Finding a tick on your {pet} is unsettling, especially when it's already attached."
      },
      {
        "p": "Take a breath. The best thing you can do is remove it calmly and quickly: the sooner a tick comes off, the better."
      },
      {
        "h": "What you'll need"
      },
      {
        "list": [
          "A tick removal tool, like a Tick Twister, or fine-tipped tweezers",
          "A small jar or zip bag",
          "Soap and water, or rubbing alcohol",
          "A helper to hold and comfort your {pet}, if you can"
        ]
      },
      {
        "h": "With a tick twister (our favourite)"
      },
      {
        "list": [
          "Part the hair so you can see where the tick meets the skin.",
          "Slide the hook under the tick, as close to the skin as you can. Pick the size that fits the tick.",
          "Twist the tool slowly in one direction. Don't pull up while you twist.",
          "Once the tick lets go, lift the tool away. The tick should come out whole, still in the hook. I know they're gross, but check (without touching it) that the whole head and mouthparts came out, so nothing is left in your {pet}'s skin."
        ]
      },
      {
        "h": "With fine-tipped tweezers"
      },
      {
        "p": "Grip the tick as close to the skin as you can, then pull straight up with slow, steady pressure. With tweezers, don't twist: it can break the tick and leave the mouthparts behind."
      },
      {
        "h": "Please don't"
      },
      {
        "list": [
          "Squeeze, crush or burn the tick, or pull it off with your fingers.",
          "Cover it with petroleum jelly, nail polish, oils or alcohol first. These don't make a tick back out, and they slow down getting it off."
        ]
      },
      {
        "h": "After it's out"
      },
      {
        "list": [
          "Wash the spot and your hands with soap and water, or wipe the spot with rubbing alcohol.",
          "Put the tick in a sealed jar or bag. Write down the date and where you think your {pet} picked it up, and keep it for about 30 days in case your vet wants to see it.",
          "You can send a photo to eTick (etick.ca) to find out what kind of tick it is. It also helps track ticks in Ontario.",
          "Watch your {pet} over the next few weeks."
        ]
      },
      {
        "h": "Your vet first if"
      },
      {
        "list": [
          "you can't get the tick out, or you're not comfortable trying",
          "part of the tick is left in the skin (a small dark spot)",
          "the bite becomes hot, red, swollen or oozy",
          "your {pet} seems tired, sore, or off their food in the weeks after a bite",
          "you'd like to talk about tick prevention. More and more vets recommend it all year in Ontario."
        ]
      },
      {
        "p": "Never use a dog flea and tick product on a cat. Some contain ingredients that are toxic to cats. Ask your vet.",
        "only": [
          "cat",
          "all"
        ]
      },
      {
        "p": "We check for ticks as we groom, and if we find one, we'll remove it and let you know."
      },
      {
        "p": "Read more in Ticks don't take winter off.",
        "linkText": "Ticks don't take winter off",
        "linkPost": "Ticks don't take winter off"
      }
    ],
    "imageDog": {
      "src": "images/tickonarmpitofdogfoundduringdrying.webp",
      "alt": "A tick found in a dog's armpit during drying"
    },
    "imageCat": {
      "src": "images/c-tickcat.webp",
      "alt": "A long-haired cat on the grooming table"
    }
  },
  {
    "title": "Doodles and curly coats: why they mat so fast",
    "topics": [
      "matting",
      "haircuts"
    ],
    "date": "2026-12-20",
    "tags": [
      "Dog Grooming",
      "Informative"
    ],
    "body": [
      {
        "p": "Curly and wavy coats, like doodles and poodle mixes, do shed."
      },
      {
        "p": "The loose hair just doesn't fall out. It gets caught in the curls, and that's where mats begin: close to the skin, where you can't see them."
      },
      {
        "p": "That's why curly coats need regular visits more than almost any other coat."
      },
      {
        "h": "Two ways to go"
      },
      {
        "p": "An easy-care trim. You let us recommend a length and style that suits your dog's coat and your routine. It's comfortable for your dog, and easier to keep."
      },
      {
        "p": "A specific look. A teddy face, a long fluffy coat, a certain style: we're happy to talk about it. Just know that longer, fuller looks take a lot more upkeep. Curly coats kept long sometimes need a visit every week or two, every 3 weeks at most, and likely every 4 weeks at the very least, plus care at home."
      },
      {
        "p": "We'll always talk you through the options and tell you honestly what each one takes."
      },
      {
        "p": "Read more in Matting isn't a length problem.",
        "linkText": "Matting isn't a length problem",
        "linkPost": "Matting isn't a length problem"
      }
    ],
    "image": "images/d-topcoat.webp",
    "imageAlt": "A curly black and white doodle-type dog on the table",
    "imageKind": "dog"
  },
  {
    "title": "What we do if we find a lump, bump or sore",
    "topics": [
      "visit",
      "itchy"
    ],
    "date": "2026-12-20",
    "tags": [
      "Dog Grooming",
      "Cat Grooming",
      "Informative"
    ],
    "body": [
      {
        "p": "Because we work over every part of your {pet}'s body, we sometimes notice things before anyone else: a new lump, a scab, a sore spot, or a change in the skin."
      },
      {
        "h": "When we find something"
      },
      {
        "list": [
          "We tell you at pickup and show you where it is.",
          "We note it in your {pet}'s file, so we can see if it changes over time.",
          "We work gently around it and avoid anything that could irritate it.",
          "We suggest a vet check."
        ]
      },
      {
        "p": "What we never do is diagnose. Only your vet can tell you that. Our job is to make sure you know it's there."
      },
      {
        "p": "Read more in Skin changes we watch for.",
        "linkText": "Skin changes we watch for",
        "linkPost": "Skin changes we watch for"
      }
    ]
  },
  {
    "title": "Your {pet}'s eyes: when to see the vet first",
    "topics": [
      "nails"
    ],
    "date": "2026-12-20",
    "tags": [
      "Dog Grooming",
      "Cat Grooming",
      "Informative"
    ],
    "body": [
      {
        "p": "Eyes are not to be messed with! We always remember Dr. Watson telling us that during our days at Holland Landing Animal Hospital."
      },
      {
        "p": "We're careful with everything near the eyes, and some things are a hard stop."
      },
      {
        "h": "What we do at every visit"
      },
      {
        "p": "We keep hair away from the eyes so it doesn't poke or irritate them, and we protect the eyes with a lubricant during the groom. That habit also means we notice when something looks different."
      },
      {
        "h": "Your vet first if your {pet}"
      },
      {
        "list": [
          "is squinting or holding an eye shut",
          "has red, cloudy or weepy eyes",
          "is pawing or rubbing at an eye"
        ]
      },
      {
        "p": "If we notice any of these at a visit, we stop and let you know. Grooming may be discontinued if deemed unsafe or inappropriate to continue due to medical concerns."
      },
      {
        "p": "Read more in Hair in the eyes? Not on our watch.",
        "linkText": "Hair in the eyes? Not on our watch",
        "linkPost": "Hair in the eyes? Not on our watch"
      }
    ],
    "imageDog": {
      "src": "images/sideviewofpuppycutehairineye.webp",
      "alt": "A dog's eye up close, side view"
    },
    "imageCat": {
      "src": "images/c-shauntraeyes.webp",
      "alt": "Shauntra checking a cat's eyes up close"
    }
  },
  {
    "title": "Hairless cats aren't easier",
    "topics": [
      "bathing",
      "science"
    ],
    "date": "2026-12-20",
    "tags": [
      "Cat Grooming",
      "Informative"
    ],
    "body": [
      {
        "p": "Hairless cats, like the Sphynx, look like they'd be the easiest cats to groom."
      },
      {
        "p": "No hair, no mats, no shedding. In reality, they need some of the most regular care of any cat."
      },
      {
        "p": "Without hair to soak up the skin's oil, it builds up on the skin itself. The grease and build-up can be unreal: on the skin, in the skin folds, around the nails and in the ears."
      },
      {
        "p": "That's why hairless cats need regular baths, plus ears, eyes and nails cared for on a steady schedule, often as often as every week."
      },
      {
        "p": "So no, hairless cats aren't cheaper to groom. A horse of a different colour, for sure! Just ask any hairless cat owner about the oil spots all over their home!"
      }
    ]
  },
  {
    "title": "Bathing your {pet} at home between visits",
    "topics": [
      "bathing"
    ],
    "date": "2026-12-20",
    "tags": [
      "Dog Grooming",
      "Cat Grooming",
      "Informative"
    ],
    "body": [
      {
        "p": "Sometimes a bath can't wait: a roll in something smelly, a muddy walk."
      },
      {
        "p": "If you bathe at home, a few things make a big difference."
      },
      {
        "list": [
          "Use a product made for pets. People shampoos are made for human skin, not your {pet}'s.",
          "Rinse, rinse, rinse. Leftover shampoo can irritate the skin. Keep rinsing until the water runs clear and the coat doesn't feel slippery.",
          "Don't skip the conditioner! Even if you just work some onto damp coat with your hands",
          "Dry completely, right down to the skin. A coat that stays damp underneath can lead to skin trouble, and it mats faster.",
          "Don't bathe a matted coat. Water tightens mats. Book a visit instead.",
          "Concerned about overbathing? As long as you're using quality products and good practices, you can't overdo it!"
        ]
      },
      {
        "p": "Read more in Too many baths, or too few?",
        "linkText": "Too many baths, or too few?",
        "linkPost": "Too many baths, or too few?"
      }
    ],
    "imageDog": {
      "src": "images/doginshowercap.webp",
      "alt": "A dog in a pink shower cap at bath time"
    },
    "imageCat": {
      "src": "images/catbath1.webp",
      "alt": "A wet cat being gently held during the bath"
    }
  },
  {
    "title": "Can you sedate my {pet}?",
    "topics": [
      "visit"
    ],
    "date": "2026-12-20",
    "tags": [
      "Dog Grooming",
      "Cat Grooming",
      "Informative"
    ],
    "body": [
      {
        "p": "No, groomers can't sedate pets."
      },
      {
        "p": "Sedatives are prescription medicine, and only a veterinarian can give or prescribe them."
      },
      {
        "p": "What we do instead is go at your {pet}'s pace. We take breaks, we let them settle, and we stop if they're too stressed. Every visit is one-on-one, so there's no rush."
      },
      {
        "p": "If your vet has prescribed something to help your {pet} relax, please follow your vet's instructions and tell us when you book."
      },
      {
        "p": "Read more in Worried about your {pet} at the groomer?",
        "linkText": "Worried about your {pet} at the groomer?",
        "linkPost": "Worried about your {pet} at the groomer?"
      }
    ],
    "imageDog": {
      "src": "images/shauntrawithdogrestingontablepostgroom.webp",
      "alt": "Shauntra with a black dog resting calmly on the table"
    },
    "imageCat": {
      "src": "images/shauntrakittenfacetoface.webp",
      "alt": "Shauntra face to face with a relaxed cat on the table"
    }
  },
  {
    "title": "Ears: what we check, and when to see the vet",
    "topics": [
      "nails"
    ],
    "date": "2026-12-20",
    "tags": [
      "Dog Grooming",
      "Cat Grooming",
      "Informative"
    ],
    "body": [
      {
        "p": "Ears can hide a lot."
      },
      {
        "p": "At a visit we look at your {pet}'s ears, and if something looks or smells different, we tell you. Ear cleaning is on our menu, too and we have a variety of products at our disposal."
      },
      {
        "h": "At home"
      },
      {
        "p": "If your vet says it's OK to clean your {pet}'s ears, use a cleaner your vet recommends and wipe only the parts you can see. Never use cotton swabs: they can push wax and debris deeper into the ear."
      },
      {
        "h": "See your vet if you notice"
      },
      {
        "list": [
          "a smell",
          "redness, discharge or more wax than usual",
          "head shaking or scratching at the ears",
          "your {pet} doesn't like their ears touched"
        ]
      }
    ],
    "imageDog": {
      "src": "images/d-shiba-bandana.webp",
      "alt": "A Shiba Inu in a purple bandana, ears up"
    },
    "imageCat": {
      "src": "images/c-ears.webp",
      "alt": "A close-up of a cat's ear"
    }
  },
  {
    "title": "Hairballs and grooming",
    "topics": [
      "matting"
    ],
    "date": "2026-12-20",
    "tags": [
      "Cat Grooming",
      "Informative"
    ],
    "body": [
      {
        "p": "Cats swallow loose hair when they groom themselves, and some of it can come back up as a hairball."
      },
      {
        "p": "Regular brushing and combing can help to cut down on hairballs. They're more common in long-haired cats though any cat can experience them."
      },
      {
        "p": "Regular grooming visits help by taking out loose undercoat before your cat swallows it."
      },
      {
        "h": "Call your vet if your cat"
      },
      {
        "list": [
          "keeps retching or gagging without bringing anything up",
          "is vomiting, tired, or hasn't eaten in a day or two",
          "seems to be coughing (this can be a breathing problem, not a hairball)"
        ]
      },
      {
        "p": "Never give a hairball remedy or laxative without your vet's OK."
      },
      {
        "p": "Read more in How do you stop shedding? You don't want to!",
        "linkText": "How do you stop shedding? You don't want to!",
        "linkPost": "How do you stop shedding? You don't want to!"
      }
    ],
    "imageCat": {
      "src": "images/cathairrr.webp",
      "alt": "A cream cat beside a pile of brushed-out undercoat"
    }
  },
  {
    "title": "Burrs, sticks and grass seeds",
    "topics": [
      "matting"
    ],
    "date": "2026-12-20",
    "tags": [
      "Dog Grooming",
      "Cat Grooming",
      "Informative"
    ],
    "body": [
      {
        "p": "Burrs and sticky seeds love a fluffy coat."
      },
      {
        "p": "Left in, they twist into the hair and pull on the skin, just like mats."
      },
      {
        "p": "If you can, work burrs out gently with a comb, from the end of the hair toward the skin. If they're stuck close to the skin, or there are a lot of them, leave them for us. Please don't cut them out with scissors: it's very easy to cut skin by mistake."
      },
      {
        "p": "PRO TIP - For large burrs, try holding the burr, and pulling the hair away from the burr. Rather than trying to pull the burr out."
      },
      {
        "p": "Some grass seeds have sharp tips that can work into the ears, eyes, nose or between the toes. If your {pet} suddenly shakes their head, paws at an eye, sneezes a lot, or licks one paw over and over after being in long grass, see your vet though this is not common in our area."
      }
    ]
  },
  {
    "title": "When to check with your vet before a groom",
    "topics": [
      "visit",
      "life"
    ],
    "date": "2026-12-20",
    "tags": [
      "Dog Grooming",
      "Cat Grooming",
      "Informative"
    ],
    "body": [
      {
        "p": "Our rule is simple: if your vet says they can come, they can come."
      },
      {
        "h": "Please check with your vet first if your {pet}"
      },
      {
        "list": [
          "has just had surgery, stitches or a wound that's healing",
          "has just had vaccines",
          "is pregnant or nursing",
          "is unwell, or has trouble standing or moving",
          "has fleas (please treat them with your vet first)",
          "has a problem with their eyes"
        ]
      },
      {
        "p": "When you book, tell us about anything new, so we can plan the visit around it."
      }
    ],
    "imageDog": {
      "src": "images/dogsleepingongroomingtable.webp",
      "alt": "A golden retriever resting its head on the grooming table"
    },
    "imageCat": {
      "src": "images/catonpurpledresser.webp",
      "alt": "A long-haired cat relaxing in the salon"
    }
  },
  // Dec 21: Ellice's skunk post from the old site (Sep 19, 2023), pasted in chat. Light edits for spelling, plus
  // safety lines from Cornell's Riney Canine Health Center (mix fresh, never store, bleaching, when to call the vet).
  {
    "title": "Skunk SOS: what to do when your {pet} gets sprayed",
    "topics": [
      "bathing"
    ],
    "date": "2023-09-19",
    "tags": [
      "Dog Grooming",
      "Cat Grooming",
      "Informative"
    ],
    "body": [
      {
        "p": "If we can smell skunk when your {pet} arrives, we have to decline the visit. We do this out of consideration for the tenants who live above us: skunk smell gets stronger, travels and lingers. We have gathered some tips below to help you at home!"
      },
      {
        "h": "First: does your {pet} need the vet?"
      },
      {
        "p": "Call your vet right away if your {pet} was sprayed in the eyes or mouth, was sprayed heavily or more than once, or was bitten or scratched by the skunk. If the eyes were sprayed, rinse them gently with cool water first."
      },
      {
        "h": "Skunk remedy"
      },
      {
        "p": "This homemade skunk remedy can be quite effective, but it can irritate the skin and eyes, so use caution when applying it and while it sits."
      },
      {
        "list": [
          "4 cups (1 quart) of 3% hydrogen peroxide",
          "1/4 cup of baking soda",
          "1 teaspoon of dishwashing liquid or shampoo"
        ]
      },
      {
        "p": "Mix it in an open bowl right before you use it. Never store it or put it in a closed bottle: it can burst. Throw away what's left."
      },
      {
        "p": "Hydrogen peroxide will lighten a dark coat, and it bleaches towels and clothes too."
      },
      {
        "h": "Don't rinse first!"
      },
      {
        "p": "Use a towel to wipe any extra spray off the fur, then apply your skunk remedy, or conditioner, before any water. Skunk spray is an oil. Conditioner can help break this oil down so shampoo can wash it away."
      },
      {
        "h": "Rest and repeat"
      },
      {
        "p": "Apply the mixture, being careful to avoid the eyes, ears, mouth, bum and genitals. Let it sit while you watch the skin for irritation. Wipe it off and reapply as needed until you're happy with the result."
      },
      {
        "h": "Shampoo"
      },
      {
        "p": "Once you've finished your skunk treatment, or applied conditioner, rinse well and shampoo as normal."
      },
      {
        "h": "Condition"
      },
      {
        "p": "Be sure to condition! Conditioner helps keep breaking down any skunk spray that's left, smooths the hair, and protects the skin."
      },
      {
        "p": "Over the next few days, call your vet if your {pet} seems weak or tired, stops eating, or their gums look brownish."
      }
    ],
    "image": "images/d-wigdog.webp",
    "imageAlt": "A white dog in a rainbow wig, posing for a photo",
    "imageKind": "dog"
  },
  // Dec 20: hydro ozone and skin therapy post (her wording OK Dec 20 5:29 pm). Draft: /mnt/project-files/drafts/hydro_ozone_skin_therapy_post_draft_2026-12-20.md
  {
    "title": "Hydro ozone and skin therapy: helping skin restore itself",
    "topics": [
      "bathing",
      "itchy",
      "science"
    ],
    "date": "2026-12-20",
    "tags": [
      "Dog Grooming",
      "Holistic Pet Grooming",
      "Informative"
    ],
    "keywords": "hydro ozone ozone therapy skin therapy skin restoration microbiome bacteria fungus yeast overgrowth hot spots pH hydration sebum barrier allergies licking cone elephant skin lichenification arthritis joints senior price",
    "image": "images/d-lillybath.webp",
    "imageKind": "dog",
    "imageAlt": "A dog relaxing in the hydro ozone tub",
    "body": [
      {
        "p": "We use hydro ozone therapy for two main reasons: skin therapy, and comfort for stiff, sore and arthritic joints. Here is what it does, why we use it, and what your {pet} can expect."
      },
      {
        "h": "What is a skin imbalance?"
      },
      {
        "p": "Every {pet}'s skin is home to bacteria and fungi. On healthy skin, they live in balance and cause no trouble. A skin imbalance is an overgrowth of one or the other. Hot spots, for example, are a bacterial overgrowth."
      },
      {
        "p": "It works a lot like a cold. You can spend time with someone who is sick and never catch it, unless you're already run down. Skin is the same: a healthy {pet} can come into contact with the same bacteria and fungi every day without a problem."
      },
      {
        "h": "What tips the balance?"
      },
      {
        "p": "Usually, something wears down the skin's defences first:"
      },
      {
        "list": [
          "Allergies. Many {pets} experience seasonal allergies, and the exposure is difficult or impossible to avoid.",
          "Licking and chewing. These strip away the hair and the skin's protective oil (sebum), leaving the skin exposed.",
          "Harsh products and shaving. Harsh products strip the skin, and shaving removes the coat's protection.",
          "Stress, illness and age. In our experience, many skin issues become apparent around six years of age, as the skin's ability to recover slows."
        ]
      },
      {
        "h": "How we help restore it"
      },
      {
        "p": "We don't medicate or treat the skin. We change the conditions on the skin so the overgrowth can't keep thriving, and the skin's own balance can take back over. Iv San Bernard calls this skin restoration. It means:"
      },
      {
        "list": [
          "Hydration, sealed in: water carried deep into the skin and sealed there.",
          "The right pH: bacteria and fungi overgrow when the skin's pH is off.",
          "A rebuilt barrier: conditioning before and after the shampoo (our close-open-close method), and triple oil, which mimics sebum and is included in every therapy."
        ]
      },
      {
        "p": "Once skin is restored and the {pet} is otherwise healthy, it can usually hold that balance on its own, and the hair can grow back."
      },
      {
        "h": "How to keep it balanced"
      },
      {
        "p": "A dense coat and a healthy layer of sebum are the best protection there is. They keep irritants from reaching the skin at all. Regular therapy and your hydration spray at home keep conditions right, and stopping the licking protects the progress."
      },
      {
        "h": "What hydro ozone does"
      },
      {
        "p": "Ozone is a powerful oxidizer. In the tub, it breaks down the dirt, bacteria, fungus and irritants it comes into contact with. Ozone is unstable, so as it works it breaks down into plain oxygen, leaving no residue behind."
      },
      {
        "p": "Chronically irritated skin can thicken, wrinkle and toughen. The technical term is lichenification, often nicknamed \"elephant skin\". These folds trap dirt, debris and irritants that a routine bath, even with a scrub, can't remove. Hydro ozone reaches deeper than the surface layer of the skin. Ozone is also valued for its anti-inflammatory properties and for increasing circulation, which promotes healing."
      },
      {
        "h": "For stiff and sore joints"
      },
      {
        "p": "Your {pet} doesn't stand in the tub. The water's buoyancy takes the weight off their joints, and they rest comfortably on a support bar, with other supports added as needed. Calmer inflammation and better circulation help ease stiffness. Many of our seniors walk out looser than they came in, and some come out running."
      },
      {
        "h": "Comfort, every step"
      },
      {
        "list": [
          "Treats are your call. We always ask first, we have options to choose from, and you're welcome to bring your {pet}'s own.",
          "A warm towel wrap whenever they need to sit or soak while wet.",
          "Comfortable supports set up to meet each {pet}'s needs.",
          "Silent application. Oils go on by dropper, because many {pets} dislike the hiss of a spray bottle.",
          "If it doesn't seem right for your {pet}, we don't do it. Their comfort comes first."
        ]
      },
      {
        "h": "Why it's for our regulars"
      },
      {
        "p": "Hydro ozone is a spa day that gets better with familiarity. {Pets} who come often learn the routine, settle in and enjoy it. We offer it to {pets} on a regular grooming schedule, not as a one-off, and not on top of a demanding day like a full reset groom."
      },
      {
        "h": "How long it takes"
      },
      {
        "p": "Skin renews in cycles, so meaningful change usually takes six weeks or more of regular therapy. We'll always give you the facts about what your {pet}'s skin needs, and you decide how far to go with it."
      },
      {
        "p": "Hydro ozone can be used for cats, but only in limited cases, since few cats enjoy a bubble bath. Ask us if you think your cat could benefit.",
        "only": [
          "all"
        ]
      },
      {
        "h": "Your part at home matters"
      },
      {
        "p": "This is the part we talk about most. Five minutes of licking can undo the progress made in the tub and with your sprays at home."
      },
      {
        "list": [
          "A cone, if needed, is often worth it. We know it's hard to see, but in the long run it protects the progress you're working toward.",
          "Use your hydration spray diligently. It's a base of distilled water with the same humectants and emollients we use in the bath, hand-selected for your {pet}'s needs, and it aims to help restore their own sebum. Used consistently, it can make a remarkable difference.",
          "Soos Rescue Cream offers real relief for sore, itchy spots.",
          "Please wait 48 hours after a therapy before applying any flea or tick product that goes on the skin.",
          "Some flaking can be normal as skin renews. Let us know what you see."
        ]
      },
      {
        "h": "Work with your vet"
      },
      {
        "p": "We work alongside your vet, never in place of them. If skin is open, bleeding, crusted, lumpy or getting worse, please see your vet, and we are happy to work with anything they prescribe."
      },
      {
        "h": "Why it costs what it does"
      },
      {
        "list": [
          "Specialized products, used generously. Iv San Bernard therapy lines and oils are professional and costly, and depleted skin soaks them up. We use what the skin needs, not just enough to get by.",
          "Specialized equipment. The hydro ozone system is a significant investment and uses a large volume of warm water every session. The tub and machine parts are sanitized after every use.",
          "Training. Ellice holds the Iv San Bernard Pet Skin Academy Skin and Coat Science certification and has completed the Iv San Bernard Case Study Mentorship. That training decides which products, which steps and how much, for your {pet}, that day.",
          "Unhurried, one-on-one care, with comfort extras that are never an extra charge."
        ]
      },
      {
        "p": "Curious if your {pet} would benefit? Ask us at their next visit."
      },
      {
        "p": "Learn more about the nail bed build-up we often see in Itchy feet and orange-brown nail beds.",
        "linkText": "Itchy feet and orange-brown nail beds",
        "linkPost": "Itchy feet and orange-brown nail beds"
      }
    ]
  },
  // Dec 19: cat panting post (her answers Dec 19). Sources: /mnt/project-files/drafts/cat_panting_post_draft_2026-12-19.md
  {
    "title": "When a cat pants, we stop",
    "topics": ["bathing", "visit"],
    "date": "2026-12-19",
    "tags": [
      "Cat Grooming",
      "Informative"
    ],
    "keywords": "panting pant open mouth breathing stress breaks overheating heat matting pelt dryer vet emergency",
    "image": "images/c-drying.webp",
    "imageKind": "cat",
    "imageAlt": "A relaxed long-haired cat with eyes closed, being dried by hand",
    "body": [
      {
        "p": "Dogs pant all the time. Cats don't. A healthy cat breathes through their nose, and you usually can't see or hear them breathing unless you look very closely."
      },
      {
        "p": "So when a cat opens their mouth and pants, it means something."
      },
      {
        "h": "Why cats pant"
      },
      {
        "p": "Veterinary sources list a short set of reasons:"
      },
      {
        "list": [
          "Stress or fear. Car rides, vet visits and grooming can all set it off.",
          "Overheating.",
          "Hard play. Cats pant far less readily than dogs, but it can happen.",
          "Pain or a medical problem, including heart and breathing conditions. Only a vet can tell these apart."
        ]
      },
      {
        "p": "One thing that isn't panting: the Flehmen response. That's when a cat opens their mouth for a few seconds to take in a smell. It's brief and completely normal."
      },
      {
        "h": "Why it's a full stop for us"
      },
      {
        "p": "Whatever the reason, a panting cat is telling us they've reached their limit. So the moment Shauntra sees it, everything stops. No combing, no clippers, no \"just one more minute.\""
      },
      {
        "p": "The cat gets a quiet break to catch their breath, at their own pace. We only carry on once their breathing is back to normal and they're relaxed again. If that takes several breaks, it takes several breaks."
      },
      {
        "img": "images/c-wrapped.webp",
        "alt": "A freshly bathed cat wrapped snugly in a towel, whiskers forward"
      },
      {
        "p": "If a cat doesn't settle, we stop for the day and call you, and we'll suggest a check with your vet. Their safety comes before finishing the groom."
      },
      {
        "p": "Because overheating is one cause of panting, drying gets extra care. We use specialized dryers that monitor temperature and have many safety features. A cat is never left unattended with a dryer, and most of the drying is done by hand by Shauntra."
      },
      {
        "h": "Where we see it most"
      },
      {
        "p": "Panting is most likely during the hardest grooms: heavy matting and pelt removal. A matted coat pulls on the skin and can be very sore underneath, and every cat handles that differently. These grooms are demanding and carry a real risk of injury, so Shauntra watches every breath."
      },
      {
        "p": "For some of these grooms, Ellice works alongside her. That isn't just an extra pair of hands to hold the cat. It's another set of experienced, trained hands, helping as well as holding, so the work stays as gentle and safe as possible. Shauntra rarely needs help with cats, and she could do it on her own. We do it because it's in the best interest of the cat on the table. It's also why we can't have an owner hold for us: these grooms need trained hands."
      },
      {
        "p": "The best fix is never needing a groom like that. Read Matting isn't a length problem.",
        "linkText": "Matting isn't a length problem",
        "linkPost": "Matting isn't a length problem"
      },
      {
        "p": "Cats on a regular schedule stay comfortable, and their visits stay calm and predictable. See How often should my cat be groomed?",
        "linkText": "How often should my cat be groomed?",
        "linkPost": "How often should my {pet} be groomed?"
      },
      {
        "h": "At home"
      },
      {
        "p": "If your cat pants after hard play or on a hot day, let them rest somewhere cool and quiet. It should settle once they calm down."
      },
      {
        "p": "Call your vet right away if:"
      },
      {
        "list": [
          "the panting starts suddenly, with no obvious reason",
          "it doesn't stop once your cat has rested and calmed down",
          "their gums look pale, white, blue, grey or yellow",
          "they're also coughing or gagging, or they collapse",
          "they pant or cry in the litter box"
        ]
      },
      {
        "p": "We're groomers, not vets. When it comes to breathing, don't wait and see: call your vet."
      }
    ]
  },
  // SH-24 (Dec 18). DOGS banner = Bruiser at the window. A second Bruiser photo for inside the post is still to come:
  // add images/d-bruiser.webp and remove "placeholder" on the photo below (hidden until then).
  {
    "title": "\"But they seem fine\": how {pets} hide pain",
    "topics": ["nails", "life", "visit"],
    "date": "2026-12-18",
    "tags": [
      "Dog Grooming",
      "Cat Grooming",
      "Informative"
    ],
    "keywords": "pain hiding hide pain signs dental teeth mouth arthritis joints senior limping vet",
    "imageCat": {
      "src": "images/c-grammy-holiday-banner.webp",
      "alt": "Grammy, a grey long-haired cat, sitting calmly in a holiday bow"
    },
    "imageDog": {
      "src": "images/d-bruiser-window.webp",
      "alt": "Bruiser, one of our Boston Terriers, in a striped hoodie looking out the window"
    },
    "body": [
      {
        "p": "Your {pet} can be sore every day and still eat their dinner, play and greet you at the door. It isn't that they're fine. Many {pets} are simply very good at not showing it."
      },
      {
        "h": "Our own Bruiser",
        "only": [
          "dog",
          "all"
        ]
      },
      {
        "img": "images/d-bruiser.webp",
        "alt": "Bruiser, one of our Boston Terriers",
        "placeholder": true,
        "only": [
          "dog",
          "all"
        ]
      },
      {
        "p": "Bruiser is one of our two Boston Terriers. He hurt his leg in August, when he was still under a year old. His vet was on the fence about surgery, because clinically, he looked good. He's so young, and we didn't want him dealing with more than he had to as he got older, so we went ahead.",
        "only": [
          "dog",
          "all"
        ]
      },
      {
        "p": "At his rechecks, it was the same story: rehab, another recheck, and \"clinically, he looks good\". His vet told us he was making it really hard on her, because he looked so good. The doubt was still there, so we went ahead with a second surgery.",
        "only": [
          "dog",
          "all"
        ]
      },
      {
        "p": "After that surgery, his vet called us. She said she had never seen anything like it, and it had been quite a difficult surgery. He was in rough shape, and in so much pain.",
        "only": [
          "dog",
          "all"
        ]
      },
      {
        "p": "And he seemed completely fine. He'd go for walks if you let him. He wanted to play. He was doing all the things.",
        "only": [
          "dog",
          "all"
        ]
      },
      {
        "p": "There are a million stories like this. Our {pets} are good at hiding pain.",
        "only": [
          "dog",
          "all"
        ]
      },
      {
        "h": "Why they hide it"
      },
      {
        "p": "Vets describe it as a survival response. In the wild, cats are mid-level predators: hunters, but also hunted. A cat that shows it's hurt or sick becomes an easier target, so hiding pain kept them safe. That instinct is still there in the cat on your couch.",
        "only": [
          "cat"
        ]
      },
      {
        "p": "Dogs have an instinct to hide or mask pain, which makes it hard to spot, even for vets. A dog in pain may still wag their tail and greet people.",
        "only": [
          "dog",
          "all"
        ]
      },
      {
        "p": "Excitement and nerves can cover it up too. A {pet} who is busy, excited or worried, at the vet or anywhere new, may not show pain they'd show at home."
      },
      {
        "p": "And a lot of pain comes on slowly. When changes build over weeks or months, it's easy to call it \"just getting older\". Owners tend to watch for sudden, obvious pain, like a yelp or a limp, rather than gradual changes in behaviour."
      },
      {
        "h": "Mouth pain"
      },
      {
        "p": "Much of each tooth sits below the gum line, so teeth can look healthy while problems are building underneath. By 3 years old, many dogs and cats already show signs of dental disease."
      },
      {
        "p": "Most {pets} keep eating through mouth pain[[|. A cat may still eat but scoop food out of the bowl first|]]. Signs to watch for:"
      },
      {
        "list": [
          "Bad breath that doesn't go away",
          "Red or swollen gums",
          "Chewing slowly, or dropping food",
          "Less interest in hard food or treats",
          "Drooling, or pawing or rubbing at the face",
          "Not wanting their face or mouth touched"
        ]
      },
      {
        "p": "Wondering about teeth cleaning without a vet? Read our post on cosmetic teeth cleaning.",
        "linkText": "our post on cosmetic teeth cleaning",
        "linkPost": "Cosmetic teeth cleaning for {pets}: is it safe?"
      },
      {
        "h": "Joint pain"
      },
      {
        "p": "Arthritis in cats is far more common than most people think, and it's often missed. Cats rarely limp. They change how they move instead. Researchers at NC State's pain research centre report x-ray signs of joint disease in over 90% of cats as they age, though not every cat with those changes shows pain.",
        "only": [
          "cat"
        ]
      },
      {
        "p": "Signs to watch for:",
        "only": [
          "cat"
        ]
      },
      {
        "list": [
          "Hesitating before jumping, jumping less, or choosing lower spots",
          "Sleeping more, playing less",
          "Grooming less, especially the back and back end. This can show up as a greasy coat or mats along the lower back",
          "Litter box accidents or trouble getting in and out",
          "Being more sensitive when handled, grumpier or hiding more"
        ],
        "only": [
          "cat"
        ]
      },
      {
        "p": "Arthritis is one of the most common causes of long-term pain in dogs, especially seniors. Signs to watch for:",
        "only": [
          "dog",
          "all"
        ]
      },
      {
        "list": [
          "Slow to get up, or groaning when lying down or standing",
          "Not wanting to use stairs, jump into the car or go as far on walks",
          "Sitting or lying down during walks",
          "Slipping on smooth floors, or shifting weight off one leg",
          "Licking or chewing at one spot, like a joint",
          "Restless, can't get comfortable, or pacing",
          "Grumpy when touched in certain places, or not wanting to be brushed"
        ],
        "only": [
          "dog",
          "all"
        ]
      },
      {
        "p": "Long nails change how a dog stands and walks, too. Read Long nails hurt.",
        "linkText": "Long nails hurt",
        "linkPost": "Long nails hurt",
        "only": [
          "dog",
          "all"
        ]
      },
      {
        "h": "And more"
      },
      {
        "p": "Pain doesn't only show up in the mouth and joints. Some general changes worth noticing in any {pet}:"
      },
      {
        "list": [
          "Eating or drinking less, or weight loss",
          "Sleeping more, or hiding and keeping to themselves",
          "Accidents in the house[[| or outside the litter box|]]",
          "Panting at rest, squinting or half-closed eyes",
          "A change in personality: snappier, quieter or clingier than usual"
        ]
      },
      {
        "p": "These signs have many possible causes, not only pain, so your vet is the right person to look."
      },
      {
        "p": "Vets even use cats' faces to read pain. The Feline Grimace Scale scores ear position, how tightly the eyes are closed, muzzle tension, whisker position and head position.",
        "only": [
          "cat"
        ]
      },
      {
        "h": "Why we notice"
      },
      {
        "p": "A groom is hands-on, nose to tail. We see how your {pet} stands, how they move on and off the table, what they'd rather we didn't touch, and how their skin and coat look in places that are hard to see at home. We can't diagnose, and we'll never guess. If we notice something, we'll tell you what we saw so you can check with your vet. See Skin changes we watch for.",
        "linkText": "Skin changes we watch for",
        "linkPost": "Skin changes we watch for"
      },
      {
        "p": "It's also one of the reasons we work one-on-one and at your {pet}'s pace. A {pet} who's sore somewhere gets breaks, gentle positioning and a groom that works around them, not through them."
      },
      {
        "h": "When to see your vet"
      },
      {
        "p": "You know your {pet} best. If something seems different, even if it's small and even if they're still eating and playing, book a visit with your vet. If your {pet} seems to be in a lot of pain suddenly, call your vet or the nearest emergency vet."
      }
    ]
  },
  {
    "title": "Our philosophy: do no harm, pets are family",
    "topics": ["start"],
    "date": "2026-11-27",
    "pinned": 1,
    "tags": [
      "Dog Grooming",
      "Cat Grooming",
      "Holistic Pet Grooming"
    ],
    "image": "images/crzyselfie-team.webp",
    "imageKind": "any",
    "imageAlt": "Shauntra and Ellice in front of the salon",
    "body": [
      {
        "p": "Everything we do starts with one rule: do no harm."
      },
      {
        "p": "That rule came from experience. We've both spent years in vet clinics, kennels and grooming rooms, and we've learned how much a {pet}'s comfort shapes every visit. We've done things the way we were taught, and we've since learned better. When you know better, you do better."
      },
      {
        "h": "Your {pet} sets the pace"
      },
      {
        "p": "We don't decide a groom is happening no matter what. Your {pet} tells us what they're ready for, and that shapes the service. Some days that's a full groom. Some days it's a bath and a brush, or just a nail trim and a treat, and we build from there. We work with them, never against them, and we'd rather take a little longer than ever force something."
      },
      {
        "p": "A calm {pet} is also a safer {pet}. It's better for their skin, better for their coat and better for the next visit."
      },
      {
        "h": "We try to understand, so we can help"
      },
      {
        "p": "A {pet}'s skin, coat and behaviour are all clues. We look closely and ask a lot of questions, and we try to understand why something is happening before we decide what to do about it. Often the real answer is in the coat, the skin, the products or the routine, and not in the haircut."
      },
      {
        "p": "That's also why we'll happily spend time talking with you. We'd rather you leave informed than just leave with a clean {pet}. You should know why we recommend what we do, what the options are and what they mean for your {pet}, so you can decide what's right for your family. For any medical concern, we'll always point you to your vet."
      },
      {
        "h": "Family, not just pets"
      },
      {
        "p": "Your {pet} isn't a pet to us. They're part of your family, and we treat them that way. We remember their quirks, their favourite spots and what scared them last time. We're a mother-and-daughter team, so family matters to us too."
      },
      {
        "p": "If you'd like the full story of how we got here, you'll find it on our About us page."
      }
    ]
  },
  {
    "title": "Fleas: why a flea bath isn't enough",
    "topics": ["itchy"],
    "date": "2026-12-01",
    "low": true,
    "tags": [
      "Dog Grooming",
      "Cat Grooming",
      "Informative"
    ],
    "keywords": "flea fleas flea bath eggs larvae flea dirt tapeworm",
    "image": "",
    "imageDog": {
      "src": "images/d-bowafterbath.webp",
      "alt": "A freshly bathed dog wearing a bow"
    },
    "imageCat": {
      "src": "images/c-shauntrabath.webp",
      "alt": "Shauntra smiling while bathing a kitten"
    },
    "body": [
      {
        "p": "Finding a flea on your {pet} can feel like an emergency, and a flea bath is often the first thing people reach for. Here's why that alone won't solve the problem."
      },
      {
        "h": "What you see is only about 5%"
      },
      {
        "p": "Adult fleas on your {pet} are only about 5% of the problem. The rest are eggs, larvae and pupae (cocoons) hiding in bedding, carpets, rugs and furniture around your home."
      },
      {
        "list": [
          "Eggs, about 50%: they fall off your {pet} wherever they go. One female flea can lay around 2,000 eggs in her lifetime.",
          "Larvae, about 35%: hiding deep in carpets, cracks and bedding, away from the light.",
          "Pupae, about 10%: protected in a cocoon, they can wait weeks or even months for a host to walk by.",
          "Adults, about 5%: the ones you actually see."
        ]
      },
      {
        "p": "In a typical home, the whole cycle takes about 3 to 6 weeks, and it keeps going until it's broken."
      },
      {
        "h": "Why a flea bath doesn't work"
      },
      {
        "p": "A bath can wash away the adult fleas on your {pet} that day. It does nothing for the eggs, larvae and pupae in your home, and those keep hatching into new fleas that jump right back on. Breaking the cycle means treating your {pet} AND your home, and the best plan comes from your vet."
      },
      {
        "h": "Signs to look for"
      },
      {
        "list": [
          "Scratching, biting or licking, especially around the lower back and the base of the tail",
          "Tiny dark specks (flea dirt) in the coat. On a damp white paper towel, flea dirt turns reddish-brown",
          "Red bumps, scabs or hair loss",
          "Fleas moving through the coat",
          "Small, rice-like segments near the tail (fleas can spread tapeworms)"
        ]
      },
      {
        "p": "For cats, fleas are a much bigger concern than ticks. Fleas can take over a home, and even indoor cats can get them, carried in on people or other pets. Never use dog flea products on cats: some contain ingredients that are toxic to cats.",
        "only": [
          "cat",
          "all"
        ]
      },
      {
        "h": "Our flea policy"
      },
      {
        "p": "We can't groom a {pet} with fleas. If we find fleas during a visit, we'll send your {pet} home and recommend calling your vet for treatment."
      },
      {
        "p": "Flea eggs fall off wherever a {pet} goes, so please be respectful of the other pets who visit our salon. If you know your {pet} has fleas, contact your vet first, and rebook with us once they're cleared."
      },
      {
        "p": "We can't diagnose or treat fleas. Please talk to your vet about the right treatment and prevention for your {pet}."
      }
    ]
  },
  {
    "title": "Seasonal allergies vs. food allergies",
    "topics": ["science", "itchy"],
    "date": "2026-11-30",
    "tags": [
      "Dog Grooming",
      "Cat Grooming",
      "Informative"
    ],
    "image": "",
    "body": [
      {
        "p": "Itchy skin, red ears, chewed feet... When a {pet} has skin trouble, food often gets the blame. Food allergies are real, but in our experience, and according to veterinary research, they're behind far fewer skin issues than most people think."
      },
      {
        "h": "Environmental allergies are MUCH more common"
      },
      {
        "p": "Environmental allergies (often called seasonal allergies), to things like pollen, grass, dust and mould, cause most allergy-related skin issues. Food allergies make up a minority: research puts them at roughly 10 to 25% of {pets} with allergic skin disease."
      },
      {
        "h": "How they tend to look different"
      },
      {
        "list": [
          "Environmental allergies come and go. The skin gets a little better, then a little worse, day to day and week to week, often flaring with the seasons or after time outdoors.",
          "Food allergies don't take breaks. As long as the {pet} keeps eating the food, the itch stays steady, all year long.",
          "When food allergies do affect the skin, they can be severe. The face, ears, feet and rear end can become raw and lose hair."
        ]
      },
      {
        "h": "Age plays a role"
      },
      {
        "p": "In our experience, skin issues often become more noticeable and persistent around 6 to 7 years of age. As {pets} get older, their skin's ability to heal slows down, and stress can add to it. That's one more reason we focus on prevention early."
      },
      {
        "h": "Think it's food? Do it properly"
      },
      {
        "p": "The only reliable way to know is a strict elimination diet trial, guided by your vet. That means a novel protein (one your {pet} has never eaten) or a special hydrolyzed diet, and NOTHING else. No treats, no table scraps, no flavoured chews or medications."
      },
      {
        "list": [
          "Plan for at least 8 weeks. Most food-allergic {pets} improve within 5 to 8 weeks, and some take longer.",
          "If the skin improves, the old food is brought back. If the itch returns, then settles again on the trial diet, that's how a food allergy is confirmed.",
          "Blood, saliva and hair tests for food allergies aren't reliable."
        ]
      },
      {
        "p": "A food trial is a big commitment, and switching foods back and forth without a plan can make answers harder to find. If your {pet}'s skin issues come and go, it's worth asking your vet whether environmental allergies could be the cause."
      },
      {
        "h": "Where we come in"
      },
      {
        "p": "Whatever the cause, healthy skin is better able to defend itself. Regular bathing, hydration and keeping build-up off the skin all help support the skin barrier, especially during allergy season. Learn more in Itchy feet and orange-brown nail beds.",
        "linkText": "Itchy feet and orange-brown nail beds",
        "linkPost": "Itchy feet and orange-brown nail beds"
      },
      {
        "p": "We can't diagnose allergies or recommend diets. Please talk to your veterinarian about any concerns."
      }
    ],
    "imageDog": {
      "src": "images/d-redpaw.webp",
      "alt": "A red mark on a dog's paw, between the toes",
      "full": true
    },
    "imageCat": {
      "src": "images/c-kittytoy.webp",
      "alt": "An orange kitten sniffing a colourful toy on the grooming table"
    }
  },
  {
    "title": "How it all started for Ellice: Scruffy's story",
    "topics": ["start"],
    "date": "2026-11-28",
    "pinned": 3,
    "tags": [
      "Dog Grooming",
      "Holistic Pet Grooming",
      "Informative"
    ],
    "image": "images/scruffyhowitallstarted.webp",
    "imageFull": true,
    "imageAlt": "Scruffy before and after: hunched and nearly hairless on top, standing tall with a full coat below",
    "body": [
      {
        "p": "Scruffy is a big part of why I went looking for answers."
      },
      {
        "p": "Early in my grooming career, I kept seeing the same heartbreaking thing: skin issues. It became clear how much chronic skin problems affect {pets} and the people who love them. The pain, the worry, the grief, and the vet bills that never seem to end."
      },
      {
        "p": "Scruffy was a senior lady with a dad who loved her VERY much. He was doing everything right. She was at Holland Landing Animal Hospital (where Shauntra and I worked at the time) routinely, getting care. And still, her ears were badly infected, she was practically hairless, and the poor girl was miserable. She chewed at herself so much that I used hemostats to pull out the hair that got wrapped around her bottom teeth."
      },
      {
        "p": "Shauntra has always pushed us to keep learning and to look for answers before problems start. She sent us off to the Atlanta {Pet} Fair (now GROOM'D), and that's where I met Dr. Cliff Faver and was introduced to Iv San Bernard. That seminar changed my career. About seven years later, I feel I truly understand how skin and coat work."
      },
      {
        "p": "Helping Scruffy wasn't quick. The learning curve was steep: so many products, each for something specific, hours of lectures, workbooks and practicals. I doubted myself constantly. Was I wasting my time? Would she ever get better? Was I putting her through more than I was helping?"
      },
      {
        "p": "The ozone bath bubbles like a jacuzzi. People love that, right? Dogs? Not so much at first! It took Scruffy some time to get used to it (I've since learned much gentler ways to introduce it). Slowly, she settled in, and she almost seemed to enjoy it. But months later, still no real progress... Turns out I hadn't been using the ozone function at all. It was just a bubble bath! No wonder I wasn't seeing progress!"
      },
      {
        "p": "All in all, it took the better part of a year. But with Iv San Bernard's teachings, products and the hydro-ozone machine, Scruffy's hair grew back. Completely."
      },
      {
        "p": "What still impresses me most when I look at her before-and-after photo is her posture. Before, she's hunched over, curled into herself, head hanging low. After, her back is straight, she's standing tall, head high. She looks proud and comfortable."
      },
      {
        "p": "Skin problems like Scruffy's don't happen overnight. It takes TIME for skin issues to become that severe. If we can spot the tiny things before they become BIG things, they're MUCH easier to manage."
      },
      {
        "p": "That's why we focus on prevention now. Avoiding what Scruffy went through is often as simple as skipping very short haircuts, using the right products for your {pet}, and keeping up with regular baths and brushing."
      }
    ],
    "imageKind": "dog"
  },
  {
    "title": "How it all started for Shauntra: how we became \"& Cats 2\"",
    "topics": ["start"],
    "date": "2026-11-28",
    "pinned": 2,
    "tags": [
      "Cat Grooming",
      "Holistic Pet Grooming"
    ],
    "body": [
      {
        "p": "Shauntra wasn't looking to groom cats at all."
      },
      {
        "p": "She started out at Goldenvale Veterinary Hospital, grooming alongside her mentor, Jane, at the same time I was working with Dr. Teasdale, the former vet and owner, and in their kennels. (She started the week after me!) Jane was always close by. She's a wonderful groomer and a good friend to this day, but she just wasn't as comfortable with cats, and her words of caution stuck with Shauntra: cats' thin skin, their stress, their unpredictable reactions, their matting. It all sounded pretty scary!"
      },
      {
        "p": "Later, at Holland Landing Animal Hospital, the demand for a cat groomer was so great that they were desperate for one. Shauntra even said to the owner at the time, Dr. Watson, \"If you need someone who grooms cats, maybe I'm not the best fit...\" This time, she'd be on her own."
      },
      {
        "p": "Shauntra and I both remember that first cat groom on her own like it was yesterday. She was TERRIFIED. I had experience handling cats from my time at Goldenvale, so I snuggled our very first kitty client close, kept them calm and feeling safe, and helped Shauntra stay calm too while she did the haircut."
      },
      {
        "p": "Looking back today, the practices we used then are even scarier. Today, we would never! But it's true: you don't know what you don't know, and we were doing the best we could with the information we had."
      },
      {
        "img": "images/c-shauntralioncut.webp",
        "alt": "Shauntra smiling and holding a cat with a dino trim",
        "caption": "Back at Holland Landing Animal Hospital: Shauntra's dino trim! She spent years perfecting her lion cuts, and it shows. We've since learned there's usually a better option for a cat's skin and coat, but on the rare occasion a cat truly needs one, hers are still clean, neat and smooth."
      },
      {
        "p": "Fast forward over 15 years, and Shauntra says cat grooming is her happy place. Her cat grooming skills are truly UNREAL. She's not fearful, and she's never forceful. She really is the cat whisperer."
      },
      {
        "p": "Even combing: I comb a cat and get nothing out. Shauntra combs the same cat and gets a whole other cat! That technique has been honed over many years, and it shows in every cat she sees."
      }
    ],
    "image": "images/c-shauntradesk.webp",
    "imageKind": "cat",
    "imageAlt": "Shauntra at the reception desk with Sylvia the cat lying on the keyboard"
  },
  {
    "title": "Our love for grooming is skin deep",
    "topics": ["start", "science", "products"],
    "date": "2026-11-28",
    "pinned": 4,
    "tags": [
      "Dog Grooming",
      "Cat Grooming",
      "Holistic Pet Grooming",
      "Informative"
    ],
    "image": "images/d-elliceholding.webp",
    "imageAlt": "Ellice smiling and holding a fluffy white dog in a red bandana",
    "body": [
      {
        "p": "We care deeply for the {pets} we see, and that care starts with their skin, the body's largest organ."
      },
      {
        "p": "We often see your {pet} more often than your vet does. We handle them longer, and we literally go through them with a fine-toothed comb. That means we're often the first to notice something new, and we'll always point it out so you can check with your vet."
      },
      {
        "p": "Years of working in an animal hospital showed us what chronic skin issues do to a {pet}. It's more than scratching, hair loss or a bad smell. It wears down their whole quality of life. Recovery can be a long, hard and expensive road, and it isn't guaranteed, especially as {pets} get older."
      },
      {
        "p": "That's why we focus on prevention. With the right products and techniques, we now rarely see painful, chronic skin problems. And when we do, we know how to help, alongside your vet."
      },
      {
        "h": "Care that goes straight to the skin"
      },
      {
        "p": "In a healthy {pet}, skin and hair are constantly renewing. When nothing is wrong on the inside, the body and the skin heal remarkably well, as long as they're given the right conditions. Our job is to give them those conditions."
      },
      {
        "p": "Every bath, every product, every brush and every trim reaches your {pet}'s skin, for better or for worse. That's exactly why we take it so seriously. For any medical concern, always work with your vet."
      },
      {
        "h": "Our products"
      },
      {
        "p": "We use a lot of Iv San Bernard, along with other products we've chosen for specific coats and needs. Here's what we look for:"
      },
      {
        "list": [
          "pH balanced: skin works best at its natural pH, and bacteria and yeast thrive when it's off balance",
          "Supports natural oils: skin makes an oil called sebum that feeds and protects it. Harsh products strip it away; good products help keep it healthy",
          "Gentle and well made: Iv San Bernard describes its products as Safe Pet Cosmetic certified and certified cruelty free"
        ]
      },
      {
        "h": "Vet-led education"
      },
      {
        "p": "Iv San Bernard USA is owned by Dr. Cliff Faver, a veterinarian who has spent decades focused on [[pet|pet|pet]] skin and coat. In his experience, caring for the skin directly with the right products often resolved stubborn, chronic skin issues more effectively than the medicated approaches he was taught, without relying on antibiotics, steroids or medicated shampoos. We've seen the same in our salon, and many veterinarians have also brought his teachings into their own practices."
      },
      {
        "h": "Did you know?"
      },
      {
        "p": "In Canada, {pet} shampoos are generally sold as everyday consumer products, not medicines. Of course, they're not meant to be medicines! But it does mean the claims on the label don't have to be tested, and the ingredients don't have to be effective, or even well suited to your {pet}'s skin. That's why we're picky about what we use, and why we trust brands that back their products with real education and results."
      }
    ],
    "imageKind": "any",
    "imageCat": {
      "src": "images/c-beforeafter.webp",
      "alt": "A long-haired tabby cat before and after a groom, with the pile of fur that came out",
      "full": true
    },
    "imageDog": {
      "src": "images/d-elliceholding.webp",
      "alt": "Ellice smiling and holding a fluffy white dog in a red bandana"
    }
  },
  {
    "title": "Why your {pet}'s hair matters",
    "topics": ["science", "haircuts"],
    "date": "2026-11-28",
    "tags": [
      "Dog Grooming",
      "Cat Grooming",
      "Holistic Pet Grooming",
      "Informative"
    ],
    "image": "images/d-hairmatters43.webp",
    "imageAlt": "A small fluffy dog before and after a groom",
    "body": [
      {
        "p": "Hair is more than looks. It's your {pet}'s first line of defence: a whole system built to protect their skin, help control their temperature and shield them from the sun."
      },
      {
        "p": "[[Coats vary a lot: short, long, curly, double-coated, shedding, hand-strippable, and more.|Cat coats vary too: short, long, curly (like a Rex), and more.|Coats vary a lot: short, long, curly, double-coated, shedding, hand-strippable, and more.]] Each one needs different care."
      },
      {
        "h": "Does my {pet} need a haircut?"
      },
      {
        "p": "[[Some dogs do. Without trimming, their coat mats and becomes uncomfortable. But many dogs are better off without one, especially double coats and coats that grow to a set length.|Very few cats do. Most cats are better off with regular baths and combing to keep their coat healthy and mat-free.|Some pets do. Without trimming, their coat mats and becomes uncomfortable. But many pets are better off without one, especially double coats and coats that grow to a set length.]]"
      },
      {
        "p": "In our experience, {pets} who get frequent short shave-downs tend to have more skin problems, hair loss and ongoing irritation, and that affects their quality of life. It may sound extreme to talk about quality of life and haircuts together, but we've seen the connection again and again."
      },
      {
        "h": "Prevention over correction"
      },
      {
        "p": "Keeping skin healthy takes far less time, money and stress than fixing it later. Often it's as simple as clipping only when needed and using the right products for your {pet}'s coat. And if something looks concerning or has changed, we'll always let you know."
      }
    ],
    "imageKind": "dog",
    "imageCat": {
      "src": "images/c-hairmatters.webp",
      "alt": "A fluffy long-haired cat lounging on a bench by the salon window"
    }
  },
  {
    "title": "\"If you're not cutting the hair, what am I paying for?\"",
    "topics": ["haircuts", "visit"],
    "date": "2026-11-28",
    "tags": [
      "Dog Grooming",
      "Cat Grooming",
      "Informative"
    ],
    "image": "images/notcuttingwhatpayfordog.webp",
    "body": [
      {
        "p": "Great question! Every full groom is nose-to-tail care:"
      },
      {
        "list": [
          "Cleansing and conditioning the skin and coat",
          "Checking the skin as we dry. We find things like ticks, fleas, lumps and bumps, and we'll let you know so you can follow up with your vet",
          "[[Brushing, combing, detangling, removing loose undercoat, hand stripping or oiling, depending on the coat|Brushing, combing, detangling and removing loose undercoat|Brushing, combing, detangling, removing loose undercoat, hand stripping or oiling, depending on the coat]]",
          "Nail trims, plus eye and ear cleaning",
          "Telling you anything we noticed along the way"
        ]
      },
      {
        "p": "All the bells and whistles, every visit."
      },
      {
        "img": "images/d-pombeforeafter.webp",
        "alt": "A black Pomeranian before (top) and after (bottom) a groom",
        "only": [
          "dog",
          "all"
        ]
      },
      {
        "h": "Who grooms your cat?",
        "only": [
          "cat",
          "all"
        ]
      },
      {
        "p": "Shauntra does our full cat grooms: the bath, combing and dematting, and any trimming or shaving if it's truly needed. Shauntra and Ellice both offer cat nail trims, and Ellice offers eye and ear cleaning. Ellice offers combing too, of course! But with Shauntra's expertise and technique, your money is better spent with her when it comes to cat combing.",
        "only": [
          "cat",
          "all"
        ]
      },
      {
        "p": "What we don't do: anal gland expression (that's a job for your vet) or teeth brushing. Wondering about teeth? Read our post on cosmetic teeth cleaning.",
        "linkText": "our post on cosmetic teeth cleaning",
        "linkPost": "Cosmetic teeth cleaning for {pets}: is it safe?"
      }
    ],
    "imageKind": "dog",
    "imageCat": {
      "src": "images/c-drying.webp",
      "alt": "A fluffy cat being gently blow-dried"
    },
    "imageAlt": "A small dog in a red bandana beside a big pile of combed-out undercoat"
  },
  {
    "title": "How often should my {pet} be groomed?",
    "topics": ["visit"],
    "date": "2026-11-28",
    "tags": [
      "Dog Grooming",
      "Cat Grooming",
      "Informative"
    ],
    "image": "images/b-cathair2.webp",
    "imageAlt": "A fluffy grey cat sitting beside a large pile of brushed-out fur",
    "body": [
      {
        "p": "{Pets} are creatures of habit. Long gaps between grooms usually mean matting, long nails and more stress at the next visit. A steady schedule keeps grooming calm and familiar, so it's never something your {pet} dreads."
      },
      {
        "h": "Skin needs it too"
      },
      {
        "p": "Skin renews its top layer about every 3 weeks. That's one skin cycle. When old skin and oil build up, it can lead to dandruff, odour, itching and skin imbalances. Imagine skipping a shower for a month!"
      },
      {
        "h": "How often?"
      },
      {
        "list": [
          "Every 3 weeks: perfect. That's one full skin cycle.",
          "Every 4 weeks: great for most coats.",
          "Every 6 weeks: good."
        ]
      },
      {
        "p": "Every cat is different. Cats tend to be greasier than dogs. Some are so greasy they need a bath EVERY month. Others do well with a bath every other month, alternating with a monthly maintenance visit.",
        "only": [
          "cat",
          "all"
        ]
      },
      {
        "p": "Dogs don't tend to be as greasy as cats, so their coat type is the main factor in how often they need grooming.",
        "only": [
          "dog",
          "all"
        ]
      },
      {
        "p": "Skin issues or allergies are also a good reason to come in more often."
      },
      {
        "h": "The bottom line"
      },
      {
        "p": "Full service grooming is booked every 2, 3, 4, 5 or 6 weeks. We aren't able to accommodate longer schedules for full service, but our single services and monthly programs are here for you. Not sure what fits? Talk to us, and we'll find the right routine for your {pet} together."
      }
    ],
    "imageKind": "cat",
    "imageDog": {
      "src": "images/d-pawout.webp",
      "alt": "A freshly groomed fluffy dog reaching a paw out on the grooming table"
    }
  },
  {
    "title": "Skin changes we watch for",
    "topics": ["science", "itchy"],
    "date": "2026-11-28",
    "tags": [
      "Dog Grooming",
      "Cat Grooming",
      "Informative"
    ],
    "image": "images/b-hyperpig.webp",
    "imageAlt": "Close-up of darkened skin on a dog",
    "body": [
      {
        "h": "Always check with your vet"
      },
      {
        "p": "We can't diagnose or give medical advice. We'll always point out what we see, and we recommend checking with your vet."
      },
      {
        "img": "images/sickskin2.webp",
        "alt": "A red, crusty sore on the skin, partly hidden by long hair"
      },
      {
        "list": [
          "Ears: redness, smell, discharge or head shaking",
          "Red or irritated spots: crusts, bumps, hair loss or odour",
          "Nail beds: orange or brown build-up, swelling, and lots of paw licking or chewing",
          "Darker skin: often in the groin, armpits and ears, and can be a sign of a long-term skin issue",
          "Hive-like bumps: sudden raised patches",
          "Lick sores: sore spots from constant licking",
          "Thick, wrinkled \"elephant skin\": the skin's way of trying to protect itself, a bit like a callus, usually linked to long-term skin problems"
        ],
        "only": [
          "dog",
          "all"
        ]
      },
      {
        "img": "images/d-ear-inflamed.webp",
        "alt": "Close-up of a dog's ear flap with red, inflamed, crusty skin",
        "only": [
          "dog",
          "all"
        ]
      },
      {
        "img": "images/skin-crusty-patch.webp",
        "alt": "A red, crusty patch of skin parted out from pale fur",
        "only": [
          "dog",
          "all"
        ]
      },
      {
        "list": [
          "Ears: redness, smell, discharge or head shaking",
          "Scabs or crusty bumps",
          "Thin or missing hair, or over-grooming one spot",
          "Dandruff or a greasy coat",
          "Lumps and bumps"
        ],
        "only": [
          "cat"
        ]
      },
      {
        "p": "Cats are experts at hiding when something's wrong, so we pay close attention.",
        "only": [
          "cat"
        ]
      },
      {
        "img": "images/hives.webp",
        "alt": "Raised pink patches on a dark-coated dog's hind legs",
        "only": [
          "dog",
          "all"
        ]
      },
      {
        "img": "images/granuloma.webp",
        "alt": "A lick sore on a dog's front leg",
        "only": [
          "dog",
          "all"
        ]
      },
      {
        "h": "Why early matters"
      },
      {
        "p": "Skin problems tend to spread and get worse with age if left alone. That's why we point out even small changes.",
        "only": [
          "cat"
        ]
      },
      {
        "img": "images/skinlesion.webp",
        "alt": "A round red patch on pink skin, with dark hair around it",
        "only": [
          "cat"
        ]
      },
      {
        "p": "Skin problems tend to spread and get worse with age if left alone. Our hydro-ozone bath can deeply cleanse skin folds and soothe the skin as part of their care, alongside your vet's treatment.",
        "only": [
          "dog",
          "all"
        ]
      },
      {
        "img": "images/skinlesion.webp",
        "alt": "A round red patch on pink skin, with dark hair around it",
        "only": [
          "dog",
          "all"
        ]
      },
      {
        "p": "The photo below shows an extreme case of thick, wrinkled \"elephant skin,\" before and after this {pet}'s very first hydro-ozone therapy bath.",
        "only": [
          "dog",
          "all"
        ]
      },
      {
        "img": "images/beforeandafterozone.webp",
        "alt": "Before and after of a white dog's belly and groin: thick, red, stained skin on the left, calm pink skin on the right",
        "only": [
          "dog",
          "all"
        ]
      }
    ],
    "imageKind": "dog",
    "imageCat": {
      "src": "images/c-ears.webp",
      "alt": "Close-up inside a cat's ear with dark, waxy build-up"
    }
  },
  {
    "title": "Triple oil, a.k.a. \"Liquid gold\"",
    "topics": ["products"],
    "date": "2026-11-28",
    "tags": [
      "Dog Grooming",
      "Cat Grooming",
      "Informative"
    ],
    "image": "images/b-tripleoil.webp",
    "imageAlt": "A bottle of our triple oil",
    "body": [
      {
        "p": "Triple oil is one of our favourite tools for small skin imbalances. We don't call it liquid gold for nothing!"
      },
      {
        "h": "What's in it"
      },
      {
        "p": "Equal parts of three Iv San Bernard ingredients:"
      },
      {
        "list": [
          "Ozonized olive oil: nourishing, with antibacterial and antifungal properties",
          "Ginkgo biloba oil: anti-inflammatory, and helps regulate the skin's oil (sebum) production",
          "Oligo elements: trace minerals and vitamins the skin needs to regenerate itself"
        ]
      },
      {
        "h": "What it does"
      },
      {
        "p": "Triple oil mimics sebum, the skin's natural oil. It's pH balanced, anti-inflammatory, anti-fungal, anti-microbial, fast absorbing and deeply penetrating."
      },
      {
        "p": "Used regularly, it helps restore the skin's balance by calming inflammation, balancing pH, and keeping yeast and bacteria in check. Yeast and bacteria are always competing: wipe one out, and the other takes over. That's why we aim for balance, not wiping anything out."
      },
      {
        "h": "Where to use it"
      },
      {
        "list": [
          "Red spots and rashes",
          "Clipper irritation",
          "Inflamed areas",
          "Red, irritated ears and facial folds (to clean them)"
        ]
      },
      {
        "h": "How to use it"
      },
      {
        "list": [
          "Shake well before using.",
          "Apply by the drop, or with a cotton ball, right onto the area.",
          "Use it regularly for the best results.",
          "For external use only."
        ]
      },
      {
        "h": "Is it safe?"
      },
      {
        "p": "It's made with simple ingredients and is safe if licked in small amounts. We have yet to see or hear of a negative reaction. Iv San Bernard describes its products as Safe Pet Cosmetic certified."
      },
      {
        "p": "Cats groom themselves constantly, so it matters that what we put on their skin is safe if licked.",
        "only": [
          "cat"
        ]
      },
      {
        "p": "We're continually blown away by the results. In our experience, used regularly, it can help restore even severely, chronically imbalanced skin."
      },
      {
        "h": "Pricing"
      },
      {
        "list": [
          "Single application: starting at {price:Triple Oil Application} plus HST",
          "1oz Take home {price:Triple Oil, 1 oz (take home)}"
        ]
      }
    ],
    "imageKind": "any"
  },
  {
    "title": "Hydration spray",
    "topics": ["bathing", "products"],
    "date": "2026-11-28",
    "tags": [
      "Dog Grooming",
      "Cat Grooming",
      "Informative"
    ],
    "image": "images/b-showercapdog.webp",
    "imageAlt": "A grey and white dog wearing a pink shower cap",
    "body": [
      {
        "p": "Hydration spray is a great way to keep skin hydrated, balanced and cared for, without the commitment of a full bath. It's made with safe, simple ingredients, and it's highly effective at encouraging skin to heal and hair to regrow by giving them the ideal conditions."
      },
      {
        "p": "Custom-made for your {pet}. We blend conditioners, oils and moisturizers, choosing from ingredients like natural silicone, silk protein, argan oil, vitamin F and anti-itch lotion."
      },
      {
        "h": "The skin is a wall"
      },
      {
        "p": "Healthy skin does a great job of keeping what's out OUT, and what's in IN. But when the bricks (skin cells) start to crack, it gets sore, raw and inflamed. Think of our hands when we were all washing and sanitizing like crazy during COVID! Those cracks give irritants, bacteria and fungus VIP access to set up shop on the skin."
      },
      {
        "p": "Healthy skin and hair depend on three things: pH balance, hydration, and a balanced microbiome (the bacteria and yeast that naturally live on the skin)."
      },
      {
        "h": "The solution to pollution is dilution"
      },
      {
        "p": "That's one of the Iv San Bernard mantras we follow and share. Hydration spray dilutes any overgrowth or irritation on the skin, drowns it out, and replaces it with things the skin likes: clean, pH-balanced hydration, often with anti-itch, deep conditioning and anti-inflammatory ingredients to encourage healing and comfort."
      },
      {
        "h": "What we can't keep DRY, we keep GREASY",
        "only": [
          "dog",
          "all"
        ]
      },
      {
        "h": "A protective barrier",
        "only": [
          "cat"
        ]
      },
      {
        "p": "Some spots are always getting wet: neck folds from drinking water, paws and bellies from wet grass, and more. We can't dry them all day, every day, but skin that stays wet breeds bacteria, and sooner or later, infection is likely.",
        "only": [
          "dog",
          "all"
        ]
      },
      {
        "p": "Hydration spray builds a protective barrier that keeps irritants from interacting directly with the skin. It acts as a sebum replacement and a sebum encourager. The goal is to help your {pet} maintain their own natural balance and defence system."
      },
      {
        "p": "When the skin needs a deeper clean, that's where our hydro-ozone bath comes in.",
        "only": [
          "dog",
          "all"
        ]
      },
      {
        "h": "How to use it"
      },
      {
        "list": [
          "Spray onto affected areas, or apply it by hand (see below).",
          "Apply liberally.",
          "Use daily, up to 4 times a day. You can't overdo it!",
          "It works as a detangler, too."
        ]
      },
      {
        "p": "[[Not every dog likes the spray bottle. Many dogs won't tolerate being sprayed. If yours is one of them, put|Not every cat likes the spray bottle. Most cats won't tolerate being sprayed, and the sound alone can send them running, so avoid spraying near your cat. Instead, put|Not every pet likes the spray bottle. Cats especially (and many dogs) won't tolerate being sprayed, and the sound alone can send a cat running. If yours is one of them, put]] some on clean hands and smooth it on, or use a dropper bottle for silent application right onto the skin."
      },
      {
        "h": "Benefits"
      },
      {
        "list": [
          "Helps keep skin comfortable and hydrated",
          "Reduces knots and tangles",
          "Helps control dander and dandruff",
          "pH balanced"
        ]
      },
      {
        "h": "Pricing"
      },
      {
        "list": [
          "Starting at {price:Hydration Spray (take home)}",
          "Discounted refills when you bring back your bottle"
        ]
      }
    ],
    "imageKind": "dog",
    "imageCat": {
      "src": "images/c-hydration.webp",
      "alt": "A wide-eyed tabby cat in a purple bandana"
    }
  },
  {
    "title": "Hair in the eyes? Not on our watch",
    "topics": ["nails"],
    "date": "2026-11-28",
    "tags": [
      "Dog Grooming",
      "Cat Grooming",
      "Informative"
    ],
    "body": [
      {
        "p": "Ever wonder if [[dogs|cats|pets]] get hair in their eyes during grooming? Of course they do! Any time we [[trim|comb or trim|trim]] around the eyes and face, some hair is almost definitely going to get in at some point.",
        "only": [
          "dog",
          "all"
        ]
      },
      {
        "p": "Ever wonder if cats get hair in their eyes during grooming? Of course they do! With all the combing and deshedding that comes with a good groom, hair can find its way in.",
        "only": [
          "cat"
        ]
      },
      {
        "p": "This one started with Ellice. Our Boston Terrier, Orka, had a lot of eye issues over the years, and caring for her eyes is what led Ellice to start using eye lubricant in the salon. Now it's standard practice for us. A little eye lube flushes out any stray hair and keeps their eyes comfortable and protected.",
        "only": [
          "cat"
        ]
      },
      {
        "img": "images/c-shauntraeyes.webp",
        "alt": "Shauntra gently wiping a fluffy cat's eyes",
        "only": [
          "cat"
        ]
      },
      {
        "img": "images/eye-inflammation.webp",
        "alt": "Hair in a dog's eye, with some redness in the corner",
        "caption": "Hair in the eye. You can also see inflammation in the corner from build-up, since removed.",
        "only": [
          "dog",
          "all"
        ]
      },
      {
        "p": "We have two Boston Terrier puppies now, and our Boston Terrier Orka had a lot of eye issues over the years. That's what led me to add eye lubricant to my grooming routine, and WHAT A GAME CHANGER! I couldn't believe how much hair I'd been leaving behind in dogs' eyes, and sending them home like that.",
        "only": [
          "dog",
          "all"
        ]
      },
      {
        "p": "It's one more way I can support the {pets} I see and make sure they're as comfortable as possible."
      },
      {
        "p": "Breeds with bigger, more prominent eyes are often more prone to eye issues and can benefit from a little extra attention. So, not to brag, but we have two different kinds of eye lube, and we can double up for extra hydration and protection.",
        "only": [
          "dog",
          "all"
        ]
      },
      {
        "p": "We use it for cats, too, especially flat-faced breeds like Persians and Himalayans.",
        "only": [
          "all"
        ]
      },
      {
        "p": "Flat-faced breeds like Persians and Himalayans have big, prominent eyes that need a little extra care. Not to brag, but we have two different kinds of eye lube, and we can double up for extra hydration and protection.",
        "only": [
          "cat"
        ]
      },
      {
        "p": "Eye lube is for comfort and protection during grooming. If you notice redness, squinting, cloudiness or discharge, please check with your vet."
      }
    ],
    "imageCat": {
      "src": "images/c-eyes.webp",
      "alt": "A Himalayan cat posing with roses and red hearts"
    },
    "imageDog": {
      "src": "images/d-hairineye.webp",
      "alt": "Close-up of hair resting on a dog's eyeball"
    }
  },
  {
    "title": "Why Perle gets worked on before her bath",
    "topics": ["haircuts", "bathing"],
    "date": "2026-11-28",
    "tags": [
      "Dog Grooming",
      "Holistic Pet Grooming",
      "Informative"
    ],
    "body": [
      {
        "p": "We usually bathe first, before combing or clipping. The bath and dry make the rest of the groom so much easier: clean hair is easier to work with and comb through, and the dryer straightens the hair and separates everything, opening up the coat so our tools can get in easily."
      },
      {
        "p": "Hand-strippable coats, like Perle's, are the exception. New hair can only grow once the old hair is pulled out from the root. If I bathed her first and then pulled all that hair out, it would pull oil (sebum) out with it, and she wouldn't be clean. Not just her hair: her skin wouldn't be clean either, which raises her risk of skin imbalances over time."
      },
      {
        "p": "Cats get worked on before their bath too, for a similar reason. Their coats are dense and greasy, and combing pulls out so much sebum, dirt and debris. If we bathed first and combed after, all of that would come out after the bath, and they wouldn't really be clean.",
        "only": [
          "all"
        ]
      },
      {
        "p": "Now, I know she doesn't look like what most people picture when they hear \"hand stripping\": a harsh, rough, wiry coat. That's exactly why knowing your hair and skin science is so important!"
      },
      {
        "p": "I can't pull the hair out from the root on a Poodle (not without causing great pain, which, obviously, no!). Their hair doesn't work that way, and they need a different grooming plan."
      },
      {
        "p": "Hair function, structure and growth cycles are different from breed to breed, within breeds, and especially in mixed breeds. Perle is a Shih-poo. Neither the Poodle nor the Shih Tzu is a hand-strippable breed... yet here she is! Genetics are weird, and that's not my wheelhouse."
      },
      {
        "p": "My wheelhouse is preventative care through grooming. We always say the {pets} set the pace. They also set the grooming routine: they tell us what they need."
      },
      {
        "list": [
          "Individualized care",
          "Focus on healthy skin",
          "Prevention over correction"
        ]
      },
      {
        "p": "Small details make big differences in our {pets}' day-to-day lives."
      }
    ],
    "image": "images/b-perle2.webp",
    "imageKind": "dog",
    "imageAlt": "Perle, a black Shih-poo with a red bow, showing off her paws"
  },
  {
    "title": "Itchy feet and orange-brown nail beds",
    "topics": ["nails", "itchy"],
    "date": "2026-11-28",
    "tags": [
      "Dog Grooming",
      "Holistic Pet Grooming",
      "Informative"
    ],
    "body": [
      {
        "p": "Does your dog chew their feet, or lick their paws for long stretches? Does your {pet} struggle with seasonal, environmental or food allergies? Then you may have seen this: an orange-brownish build-up that starts at the base of the nail, often with inflammation and a LOT of itching."
      },
      {
        "p": "It's super common, and SO itchy. No wonder some {pets} seem like they're trying to chew their feet off!"
      },
      {
        "img": "images/d-orangenailbed.webp",
        "alt": "A white dog paw held open to show orange-brown staining around the nail beds",
        "caption": "Orange-brown staining around the nail beds."
      },
      {
        "h": "What it looks like"
      },
      {
        "img": "images/n-buildup.webp",
        "alt": "Dark build-up at the base of a dog's nail, with an inflamed nail bed",
        "caption": "Dark build-up at the base of the nail, with an inflamed nail bed. The photo at the top shows the rings it can leave behind, like the rings in a tree."
      },
      {
        "h": "Why does it happen?"
      },
      {
        "p": "Bacteria and fungi live on healthy skin all the time. That's normal, and it's part of the skin's microbiome. This build-up is an overgrowth: that balance has tipped one way or the other."
      },
      {
        "p": "It works a lot like a cold. You can spend time with someone who is sick and never catch it, unless you're already run down. Skin is the same: a healthy {pet} can come into contact with the same yeast and bacteria every day without a problem. The balance tips when something wears down the skin's defences first: allergies (rarely food!), licking and chewing, stress, environmental changes and age. In our experience, many skin issues become apparent around six years of age, as the skin's ability to recover slows."
      },
      {
        "p": "Often the imbalance is secondary to something else. For example, if a dog is allergic to grass and is in it every day, the skin becomes irritated and inflamed, and that makes it easier for yeast or bacteria to overgrow."
      },
      {
        "h": "What keeps skin balanced"
      },
      {
        "list": [
          "Hydration: the main key, really. It lets skin cells move more easily, which helps the skin heal. We used to think drying out a cut was best, but now we know keeping it clean and moist (with something like Vaseline) heals it better. Same principle! Hydrated skin is less prone to imbalance and injury, and healthy pH and oil production both rely on it.",
          "Sebum: the skin's natural, greasy, waxy oil. It helps hold moisture in and acts like a slippery shield, making it harder for irritants (like that grass) to reach the skin.",
          "pH balance: how acidic or alkaline the skin is affects what can grow and thrive there. Balanced skin isn't an ideal home for overgrowth.",
          "No build-up: dryness, flakes and build-up lead to more imbalance the longer they're left."
        ]
      },
      {
        "h": "What we do"
      },
      {
        "p": "The build-up typically comes off in the bath with a good wash, which brings the skin back to \"ground zero.\" Then the goal is to keep it there: keep the build-up OFF, keep the inflammation DOWN, keep the skin HAPPY. In our experience, settling it fully takes at least two skin cycles, about 6 weeks."
      },
      {
        "img": "images/nail-cottonglove.webp",
        "alt": "Wiping build-up from a dark dog nail with a cotton glove",
        "caption": "Gently removing the build-up with a cotton glove."
      },
      {
        "img": "images/nail-chunk.webp",
        "alt": "A small chunk of build-up on a fingertip",
        "caption": "A chunk of the plaque-like build-up that came off."
      },
      {
        "p": "Yeast and bacteria work around the clock. Unless the skin gets care often enough to stay balanced, it can fall behind quickly. For smaller imbalances like this, our triple oil is a favourite."
      },
      {
        "p": "We don't medicate the skin. We change the conditions so the overgrowth can't keep thriving: hydration, the right pH and a healthy barrier. Once skin is restored and the {pet} is otherwise healthy, it can usually hold that balance on its own. Learn more in Hydro ozone and skin therapy: helping skin restore itself.",
        "linkText": "Hydro ozone and skin therapy: helping skin restore itself",
        "linkPost": "Hydro ozone and skin therapy: helping skin restore itself"
      },
      {
        "p": "Short-haired breeds are often more prone to skin imbalances, since they rely on extra oil, instead of a dense coat, for protection."
      },
      {
        "p": "Excessive licking and chewing can also be caused by pain or other medical conditions. Always check with your vet if you're concerned."
      }
    ],
    "image": "images/nail-rings.webp",
    "imageKind": "dog",
    "imageAlt": "A dog's nail with rings left behind, like the rings in a tree"
  },
  {
    "title": "Long nails hurt",
    "topics": ["nails", "life"],
    "date": "2026-11-28",
    "tags": [
      "Dog Grooming",
      "Cat Grooming",
      "Informative"
    ],
    "body": [
      {
        "p": "OUCH! Overgrown claws can curl around and grow right into the paw pad. It's painful, and it's especially common in senior cats, who scratch less.",
        "only": [
          "cat"
        ]
      },
      {
        "p": "Cat claws grow in layers that shed. Scratching helps, but many cats still need regular trims. Every 3 to 4 weeks works well for most cats.",
        "only": [
          "cat"
        ]
      },
      {
        "h": "Thick nails hurt too",
        "only": [
          "cat"
        ]
      },
      {
        "p": "Length isn't the only problem. When the old layers aren't being shed, cat nails can thicken. Thick nails can't retract properly, and that can be painful.",
        "only": [
          "cat"
        ]
      },
      {
        "p": "If your cat isn't scratching or using their nails, no matter what you offer, check with your vet. Conditions like arthritis can play a part, especially in senior cats.",
        "only": [
          "cat"
        ]
      },
      {
        "p": "OUCH! Long nails are painful. They press back into the foot with every step, and many dogs start rocking back on their feet, adjusting their stance to relieve the pressure.",
        "only": [
          "dog",
          "all"
        ]
      },
      {
        "p": "Over time, that can lead to the structure of the foot breaking down, early arthritis, a change in the way they walk, and a higher risk of other injuries. It's like favouring one sore leg until the other one gets hurt too.",
        "only": [
          "dog",
          "all"
        ]
      },
      {
        "p": "Nails are always growing, and so is the quick, the part we can't cut without bleeding. Unless they're worn down by lots of walking on concrete or asphalt, running on interlock, or digging, they get long quickly. Nails should be trimmed at least once a month, and some pups benefit from weekly trims.",
        "only": [
          "dog",
          "all"
        ]
      },
      {
        "img": "images/d-nailsbeforeafter.webp",
        "alt": "Very long, curled dog nails before a trim (left) and neat nails after (right)",
        "caption": "Before and after a nail trim.",
        "only": [
          "dog",
          "all"
        ]
      },
      {
        "h": "Ways to keep nails in good shape"
      },
      {
        "list": [
          "Professional nail trims: Ellice does our dog nail trims. Our Monthly Nail Trim Program starts at {price:Monthly Nail Trim Program} plus HST for pets on a routine annual schedule. Otherwise, a nail trim starts at {price:Nail Trim, single} plus HST. Curbside service is available on request.",
          "Scratch boards: buy one or make your own. A sliding door with a compartment to hide a treat, topped with sandpaper, then teach your {pet} to dig for it.",
          "Filing, or even a Dremel: safer at home than clipping. Remember, friction makes things hot. Don't hold the Dremel against the nail, or it can burn. Light taps are ideal.",
          "Walks: routine walks on concrete and asphalt can help."
        ],
        "only": [
          "dog",
          "all"
        ]
      },
      {
        "list": [
          "Professional nail trims: Shauntra and Ellice both offer cat nail trims. Our Monthly Nail Trim Program starts at {price:Monthly Nail Trim Program} plus HST for pets on a routine annual schedule. Otherwise, a nail trim starts at {price:Nail Trim, single} plus HST. Curbside service is available on request.",
          "Scratching posts, or anything that gets them using their claws, helps keep a healthy length."
        ],
        "only": [
          "cat"
        ]
      }
    ],
    "image": "images/b-dognails.webp",
    "imageKind": "dog",
    "imageAlt": "Close-ups of neatly trimmed dog nails",
    "imageCat": {
      "src": "images/b-catnails.webp",
      "alt": "Close-ups of a cat's nails being trimmed"
    }
  },
  {
    "title": "Ticks don't take winter off",
    "topics": ["itchy"],
    "date": "2026-11-28",
    "tags": [
      "Dog Grooming",
      "Cat Grooming",
      "Informative"
    ],
    "body": [
      {
        "p": "Ticks are just about everywhere, and they pose a serious threat to our {pets}. Their small size makes them easy to miss, and in Ontario they're on the rise. Blacklegged (deer) ticks, the ones that can carry Lyme disease, keep spreading into new areas."
      },
      {
        "p": "Yes, even indoor cats can end up with a tick. It's less likely, but ticks can hitch a ride inside on people or other pets, or come in through open windows and doors.",
        "only": [
          "cat"
        ]
      },
      {
        "img": "images/d-tinytick.webp",
        "alt": "A tiny tick attached to the skin of a black dog, found during a groom",
        "only": [
          "dog",
          "all"
        ]
      },
      {
        "p": "It's getting colder, but don't count them out. Studies show blacklegged ticks can be active whenever it's above about 4°C, and local vet techs have removed live, feeding ticks from {pets} in -4°C weather in past years. Ticks are getting BAD."
      },
      {
        "p": "Routine grooming is a great chance to catch them. We check your {pet} as we work, and if we find anything, we'll let you know."
      },
      {
        "p": "Keep a tick remover (like a tick twister) handy at home. More and more vets now recommend flea and tick prevention all year round, so ask yours what's right for your {pet}."
      },
      {
        "p": "Never use dog flea and tick products on cats. Some contain ingredients that are toxic to cats. Always ask your vet.",
        "only": [
          "cat",
          "all"
        ]
      }
    ],
    "imageCat": {
      "src": "images/c-tickcat.webp",
      "alt": "A Himalayan cat sitting on the grooming table, looking up"
    },
    "imageDog": {
      "src": "images/d-tick.webp",
      "alt": "A tick found in a dog's armpit during drying"
    }
  },
  {
    "title": "To do no harm, [[I|we|I]] refuse to...",
    "topics": ["start", "visit"],
    "date": "2026-11-28",
    "tags": [
      "Dog Grooming",
      "Cat Grooming",
      "Holistic Pet Grooming",
      "Informative"
    ],
    "body": [
      {
        "p": "[[As a groomer, I follow|As groomers, we follow|As a groomer, I follow]] a few rules: do no harm, humanity over vanity, prevention over correction, and the inside of the body is NOT [[my|our|my]] territory. That's why there are a few very common practices we won't do."
      },
      {
        "h": "1. Shave without real need"
      },
      {
        "p": "We aim to avoid shaving unless it's absolutely necessary, and we'll refuse to shave without real need. There are always exceptions, like severe matting or a medical need. It's always based on what each {pet} needs, and we'll talk it through with you to find what's safest for them. Hair is protection. It shields the skin and plays a crucial role in temperature regulation: hot or cold, inside or out."
      },
      {
        "h": "2. Premix products or use a bathing system"
      },
      {
        "p": "Mixing products ahead of time and bathing systems are SUPER convenient, but it comes at a cost. Shampoo is made to be mixed with water right before it's used. Once it's diluted, its preservatives are diluted too, and the longer it sits, the more chance bacteria and fungus have to grow in it. A 2022 veterinary dermatology study found that diluted grooming products were contaminated with bacteria far more often than undiluted ones."
      },
      {
        "p": "Bathing systems have tubes and nozzles that are near impossible to properly clean and disinfect, so whatever grows inside gets applied right to your {pet}. We mix a fresh batch for every {pet}, every bath."
      },
      {
        "h": "3. Express anal glands"
      },
      {
        "p": "Anal glands are glands INSIDE the body: not [[my|our|my]] territory. Groomers can only express them externally, and we can't confirm they've been completely emptied, which can be a problem. Normally they empty along with regular bowel movements. If they need to be emptied by hand, it's best done by your vet, who can make sure they're fully emptied and that there's nothing else going on."
      },
      {
        "p": "These things are so commonplace that they're accepted as okay, and [[I|we|I]] heckin' disagree. Our {pets} deserve better. The best, really."
      }
    ],
    "imageCat": {
      "src": "images/c-donoharm.webp",
      "alt": "A fluffy cat in a bandana relaxing in a wicker chair"
    },
    "imageDog": {
      "src": "images/d-floor.webp",
      "alt": "Ellice lying on the floor trimming the nails of a senior Golden Retriever, so he can stay comfortable"
    }
  },
  {
    "title": "Our cat highway",
    "topics": ["visit"],
    "date": "2026-11-28",
    "tags": [
      "Cat Grooming"
    ],
    "body": [
      {
        "p": "Have you heard the term \"cat highway\" before? It's another path your cat can travel, up off the floor."
      },
      {
        "p": "Cat highways are often recommended for enrichment, for cats who live with other pets (especially if they don't exactly get along), and for building confidence, coordination and muscle!"
      },
      {
        "p": "So why do we have one? It's important to us that pets feel at home here. Your pets, our pets, same thing! It's been so much fun introducing the cats in our cat room to it and seeing their reactions."
      },
      {
        "p": "Some jump right up there and make themselves comfortable. Others just aren't interested at all. They say some cats like to be up high, like tree climbers, and others prefer to lie low, like burrow dwellers. Maybe that's why!"
      },
      {
        "p": "Either way, it's been extremely cool to have more space for our cats to show off their personalities and preferences while they're here."
      },
      {
        "img": "images/cat-highway-2.webp",
        "alt": "A fluffy cat relaxing on a shelf of our cat highway"
      }
    ],
    "image": "images/c-highway2.webp",
    "imageKind": "cat",
    "imageAlt": "A fluffy grey cat on our cat highway, next to a basket"
  },
  {
    "title": "A day of skin science with our old crew",
    "topics": ["start"],
    "date": "2026-11-28",
    "tags": [
      "Dog Grooming",
      "Holistic Pet Grooming"
    ],
    "image": "images/workshopcrew.webp",
    "imageFull": true,
    "imageAlt": "Our team and the Holland Landing Animal Hospital crew smiling together with three dogs in the salon",
    "body": [
      {
        "p": "This was so much fun, being with our old crew again! Staff from Holland Landing Animal Hospital joined us on a Sunday for a day of science-focused grooming and bathing with Iv San Bernard Canada."
      },
      {
        "p": "Our wonderful doggy models, Perle, Bud and Forest, left looking and feeling fantastic after a thorough assessment, problem-solving product selection, and bath."
      },
      {
        "p": "The workshop was such a success that we just might do it more often! We hope to help groomers better understand the science of skin and hair, prevent skin imbalances, and improve quality of life for the {pets} they care for."
      },
      {
        "p": "It's all for the love of {pets}."
      }
    ]
  },
  {
    "title": "Hydro-ozone therapy: why we love it",
    "topics": ["bathing", "products"],
    "date": "2026-11-28",
    "tags": [
      "Dog Grooming",
      "Cat Grooming",
      "Holistic Pet Grooming",
      "Informative"
    ],
    "body": [
      {
        "p": "We don't advertise hydro-ozone for cats, and many cats may not be great candidates. If you think it might be right for your cat, ask us about it!",
        "only": [
          "cat"
        ]
      },
      {
        "p": "Hydro-ozone therapy is like a specialized jacuzzi. A machine bubbles ozone into the water your {pet} sits in.",
        "only": [
          "cat"
        ]
      },
      {
        "p": "Hydro-ozone therapy is like a specialized jacuzzi. A machine bubbles ozone into the water your {pet} sits in.",
        "only": [
          "dog",
          "all"
        ]
      },
      {
        "h": "What it does",
        "only": [
          "dog",
          "all"
        ]
      },
      {
        "p": "Ozone is a strong oxidizer. When it comes into contact with bacteria, fungus and odour, it breaks them down, then turns back into oxygen. Research on ozonated water and ozone-bubble baths in dogs is still growing, but it's promising: studies have found ozonated water works as well as common antiseptics at reducing bacteria on dogs' skin, and that ozone-bubble bathing helped dogs with greasy, flaky skin (seborrhea).",
        "only": [
          "dog",
          "all"
        ]
      },
      {
        "h": "What we see",
        "only": [
          "dog",
          "all"
        ]
      },
      {
        "p": "I have, more than once, put a {pet} in with bright red, inflamed skin and had them come out light pink and soothed. Or put in a stiff, achy {pet} that comes out RUNNING around. And as someone who lives with chronic pain, I've tried it myself. The relief? UNREAL.",
        "only": [
          "dog",
          "all"
        ]
      },
      {
        "p": "Ozone therapy, along with our fantastic products, lets me do what used to feel impossible. It gives me the ability to help {pets} I couldn't fathom how to help as a new groomer.",
        "only": [
          "dog",
          "all"
        ]
      },
      {
        "p": "This is why I do what I do. Yes, I love to make a pup super cute just as much as the next pet stylist, but I want to see {pets} THRIVE and BE WELL, not just look cute. We can do both, but for me, the first is SO much more important. Health is beautiful, as they say.",
        "only": [
          "dog",
          "all"
        ]
      },
      {
        "p": "Want the details? Read Hydro ozone and skin therapy: helping skin restore itself.",
        "linkText": "Hydro ozone and skin therapy: helping skin restore itself",
        "linkPost": "Hydro ozone and skin therapy: helping skin restore itself",
        "only": [
          "dog",
          "all"
        ]
      },
      {
        "p": "Hydro-ozone is a grooming service, not a medical treatment. If your {pet} has a skin or health condition, please work with your vet.",
        "only": [
          "dog",
          "cat",
          "all"
        ]
      }
    ],
    "imageKind": "dog",
    "imageCat": {
      "src": "images/c-sylviaozone.webp",
      "alt": "Sylvia the cat in the bath, wearing a pink shower cap"
    },
    "imageDog": {
      "src": "images/d-zazaozone.webp",
      "alt": "Zaza relaxing in the hydro-ozone bath, sleepy and comfy"
    }
  },
  {
    "title": "[[Most dogs don't need haircuts|Cats don't need haircuts!|Most pets don't need haircuts]]",
    "topics": ["haircuts"],
    "date": "2026-11-28",
    "tags": [
      "Dog Grooming",
      "Cat Grooming",
      "Holistic Pet Grooming",
      "Informative"
    ],
    "body": [
      {
        "p": "Groomers and haircuts are basically synonymous... but if you already know us, you know [[I have|we have|I have]] opinions about that!"
      },
      {
        "p": "Hair is your {pet}'s ARMOUR. It protects them from ticks, injury, sun and weather, helps regulate their temperature, and keeps the skin balanced. So why remove it?"
      },
      {
        "h": "Most hair stops growing on its own"
      },
      {
        "p": "[[More than 80% of dogs|Most cats|More than 80% of pets]] have what's called a PREDETERMINED length of hair. It's genetically set to grow to a certain length, and then it STOPS. It won't get any longer, but it will get denser."
      },
      {
        "p": "{Pets} that do need haircuts have an UNDETERMINED length of hair. It grows, and grows, and grows. That's a small group.",
        "only": [
          "dog",
          "all"
        ]
      },
      {
        "h": "Every dog has undercoat",
        "only": [
          "dog",
          "all"
        ]
      },
      {
        "p": "Dogs' ancestors were double coated. Even among recognized breeds, most terriers, wire- and rough-coated breeds, and even long-coated breeds HAVE undercoat. In fact, apart from hairless breeds, no dog is truly undercoat-free: every hair follicle grows a main (primary) hair along with smaller undercoat (secondary) hairs. It's just a matter of how much undercoat, and whether that coat can tolerate being cut.",
        "only": [
          "dog",
          "all"
        ]
      },
      {
        "h": "Nearly every cat has a medium coat",
        "only": [
          "cat"
        ]
      },
      {
        "p": "Iv San Bernard teaches that almost every cat has a medium coat, with lots of soft undercoat. The exceptions are breeds like the Sphynx and the Rex. The coat does real work: it helps regulate temperature, protects against the sun, and holds in the skin's natural oils. That's why no cat needs a haircut. We groom the coat instead of cutting it.",
        "only": [
          "cat"
        ]
      },
      {
        "h": "Unless... does my cat need a haircut?",
        "only": [
          "cat"
        ]
      },
      {
        "p": "Not unless there's a medical reason, or severe matting that can't otherwise be humanely resolved.",
        "only": [
          "cat"
        ]
      },
      {
        "h": "Why [[I dislike|we dislike|I dislike]] removing hair without cause"
      },
      {
        "list": [
          "It's often unnecessary. Most {pets} need grooming, but they don't need or benefit from having their hair cut.",
          "It can be very damaging. Damaged hair can't function the same way, and the more damage, the more problems we see. Skin irritation, infections and parasites like ticks are common when the hair is removed or damaged.",
          "It creates the illusion that {pets} don't need grooming for a long time. When hair is the focus, nail and skin care tend to get neglected.",
          "It's driven by misinformation. Haircuts are done with good intentions, but grooming is often made out to be very simple."
        ]
      },
      {
        "p": "That's why step one is always assessing. How can we know what will help before we know what we're working with? What will the outcome be if [[I do|we do|I do]] this? Not just today, but a year from now?"
      },
      {
        "p": "Every coat needs some form of care: combing and detangling, deshedding, hand stripping, or a haircut. There's usually a very clear choice that fits the {pet}'s needs. Choosing a haircut for a {pet} who needs to be deshedded or hand stripped makes as much sense as trying to pull the hair out of a [[dog|cat|pet]] whose hair doesn't pull. It causes pain and other problems.",
        "only": [
          "dog",
          "all"
        ]
      },
      {
        "p": "Every cat's coat needs care: bathing, combing, detangling and deshedding. Choosing a haircut for a cat who needs to be deshedded causes more problems than it solves.",
        "only": [
          "cat"
        ]
      },
      {
        "p": "WELL MAINTAINED hair gives your {pet} the best, most natural protection there is."
      }
    ],
    "imageCat": {
      "src": "images/c-haircuts.webp",
      "alt": "A fluffy black cat posing with a pumpkin and skeletons"
    },
    "imageDog": {
      "src": "images/d-twolooks.webp",
      "alt": "The same red poodle-type dog in two different trims"
    }
  },
  {
    "title": "Matting isn't a length problem",
    "topics": ["matting"],
    "date": "2026-11-28",
    "tags": [
      "Dog Grooming",
      "Cat Grooming",
      "Informative"
    ],
    "body": [
      {
        "p": "MOST PEOPLE THINK the hair gets a little too long, starts to tangle, wraps around itself, and EVENTUALLY mats. And sometimes that's true.",
        "only": [
          "dog",
          "all"
        ]
      },
      {
        "p": "But MORE OFTEN, there's a lot more hair growing in than is being shed or brushed out. It gets backed up, kind of like a traffic jam, and quickly gets compressed with less and less room to move, while even more hair is on its way in. That's why matting so often happens at the skin, not at the ends.",
        "only": [
          "dog",
          "all"
        ]
      },
      {
        "p": "MOST PEOPLE THINK the hair gets a little too long, starts to tangle, wraps around itself, and EVENTUALLY mats. For cats, that's almost never the case.",
        "only": [
          "cat"
        ]
      },
      {
        "p": "All cats, with a few exceptions, have a medium coat, and their hair is DENSE: so many follicles per square centimetre, and so many hairs per follicle, more than many dense dog breeds.",
        "only": [
          "cat"
        ]
      },
      {
        "p": "Grease plays a HUGE role too. Cats are naturally greasy, and their own \"grooming\" adds saliva to the mix. All that oil glues shedding hair together right at the skin. That's why cat mats form so incredibly tight: the matting literally starts at the skin.",
        "only": [
          "cat"
        ]
      },
      {
        "p": "So it's not a length issue. It's a DENSITY issue."
      },
      {
        "p": "If your {pet} is matting in less than 3 to 4 months, it's probably not about length.",
        "only": [
          "dog",
          "all"
        ]
      },
      {
        "h": "So how does a haircut \"prevent\" matting?"
      },
      {
        "p": "It prevents shedding. It stops the skin and hair from working normally for a while. It takes time to recover from the big chop and start growing new hair again, and when it does... BAM, matted again, and usually tightly! A vicious circle."
      },
      {
        "p": "Damaged hair is messy too. Like a Swiffer duster, it picks up everything, holds onto moisture, and mats very quickly."
      },
      {
        "p": "It's also why [[I don't|we don't|I don't]] like trimming coats that shed. Trimming doesn't stop new hair from coming in. The shed hair has even less room to move, so it mats even closer to the skin."
      },
      {
        "h": "Tangled undercoat vs. dreadlocks",
        "only": [
          "dog",
          "all"
        ]
      },
      {
        "p": "What most people (and many groomers) call matting is usually tangled undercoat. It behaves like matting, in the sense that the comb hits it and stops dead. But this hair WANTS to shed. With the right hydration, products and technique, it comes apart without pulling or force.",
        "only": [
          "dog",
          "all"
        ]
      },
      {
        "p": "A true dreadlock is different. Its centre isn't undercoat like these tangles. It's solid, like an actual dreadlock, and it just about can't be combed out. Even severe undercoat matting is still different from a dreadlock.",
        "only": [
          "dog",
          "all"
        ]
      },
      {
        "h": "Dry skin? Or dandruff?",
        "only": [
          "cat"
        ]
      },
      {
        "p": "Black cats are the easiest place to see this. A cat gets bathed, and a few days later there are visible flakes, so it gets called dry skin. But a bath fixes dry skin easily, even without conditioner, since so many products today have conditioners built in. Flakes that come back and seem STICKY and hard to get rid of are often dandruff, a sign of yeast that keeps GROWING. It's not dry skin, it's dandruff, and it's just more visible on black cats. If it keeps coming back, let us know, and check with your vet.",
        "only": [
          "cat"
        ]
      },
      {
        "h": "Why we comb BEFORE the bath",
        "only": [
          "cat"
        ]
      },
      {
        "p": "This is also why we work on cats before their bath. Combing pulls out so much sebum, dirt and debris. If we bathed first and combed after, all of that would come out after the bath, and they wouldn't really be clean.",
        "only": [
          "cat"
        ]
      },
      {
        "h": "What about keeping cool?"
      },
      {
        "p": "Shaving your {pet} won't keep them cool. A {pet} who's packed with undercoat or matted is more likely to overheat, yes. But a well-maintained coat is insulation, and insulation works both ways: it keeps heat out as well as in. Without it, heat can build up or escape quickly, and your {pet} has very little control over that beyond their immediate surroundings, like moving to another room or finding a warm spot."
      },
      {
        "p": "To solve a problem, you've got to know the cause. A band-aid isn't gonna cut it around here. We get to the ROOT of the problem."
      }
    ],
    "imageCat": {
      "src": "images/c-matting.webp",
      "alt": "A fluffy cat beside a big pile of combed-out undercoat"
    },
    "imageDog": {
      "src": "images/d-shedding.webp",
      "alt": "Two Border Terriers in red bandanas beside a big pile of combed-out undercoat"
    }
  },
  {
    "title": "Combing over shaving, all day",
    "topics": ["haircuts", "matting"],
    "date": "2026-11-28",
    "tags": [
      "Dog Grooming",
      "Cat Grooming",
      "Holistic Pet Grooming"
    ],
    "body": [
      {
        "p": "We aim to avoid shaving unless it's absolutely necessary, and we'll refuse to shave without real need. There are exceptions, but it always comes down to what's safe and best for your {pet}."
      },
      {
        "p": "[[I hate|We hate|I hate]] seeing {pets} suffer. [[I hate|We hate|I hate]] watching skin issues start slowly, only to become full-blown, chronic discomfort."
      },
      {
        "p": "[[I hate|We hate|I hate]] seeing loving pet parents frustrated with a messy {pet}, wanting all the hair gone just to get a break from the struggle. Or confused about how their {pet} got so tightly matted when they've been working so hard brushing and combing at home."
      },
      {
        "p": "[[I hate|We hate|I hate]] the misinformation about hair."
      },
      {
        "p": "[[I LOVE|We LOVE|I LOVE]] seeing {pets} thrive. That's why [[I became a groomer, and why I've|we became groomers, and why we've|I became a groomer, and why I've]] STAYED [[a groomer|groomers|a groomer]]."
      },
      {
        "p": "[[I LOVE|We LOVE|I LOVE]] combing and dematting over shaving, because it gets BETTER over time, not worse."
      },
      {
        "p": "[[I LOVE knowing I'm|We LOVE knowing we're|I LOVE knowing I'm]] working toward a better groom tomorrow: an easier groom, and a more comfortable, well-protected {pet}."
      },
      {
        "p": "For cats, combing and dematting is Shauntra's specialty. She's been perfecting her technique for over 15 years.",
        "only": [
          "cat"
        ]
      },
      {
        "h": "Isn't dematting cruel?"
      },
      {
        "p": "Only if it's done roughly, ripping through the coat and pulling on the {pet} and their skin. Take your time, use quality products, and use the RIGHT TOOLS for the job. A true dreadlock takes a long time to form, and it just about can't be combed out, so that's when shaving is the kinder choice. But most of what people call matting is really tangled undercoat that WANTS to shed, and with patience and the right tools, it comes out.",
        "only": [
          "dog",
          "all"
        ]
      },
      {
        "p": "Only if it's done roughly, ripping through the coat and pulling on the cat and their skin. Take your time, use quality products, and use the RIGHT TOOLS for the job. Most of what people call matting is really tangled undercoat that WANTS to shed, and with patience and the right tools, it comes out.",
        "only": [
          "cat"
        ]
      },
      {
        "p": "Shaving isn't always the gentler option, either. A {pet} has to stand and tolerate a vibrating tool all over their body, plus scissoring and more. Combing can often be done while the {pet} lies down, at a slower, gentler pace."
      },
      {
        "p": "You love your {pet} like family, that much is clear. Let's make sure you have the knowledge to help them avoid grooming-related issues and THRIVE."
      }
    ],
    "imageCat": {
      "src": "images/c-dematting.webp",
      "alt": "A white cat beside a huge pile of combed-out undercoat"
    },
    "imageDog": {
      "src": "images/d-topknot.webp",
      "alt": "A long-coated dog with a neat topknot, coat brushed out and kept long"
    }
  },
  {
    "title": "How do you stop shedding? You don't want to!",
    "topics": ["science", "matting"],
    "date": "2026-11-28",
    "tags": [
      "Dog Grooming",
      "Cat Grooming",
      "Informative"
    ],
    "body": [
      {
        "p": "Spoiler: THEY ALL SHED. Even the {pets} that \"don't.\""
      },
      {
        "p": "Even hairless breeds shed: they shed skin cells instead of hair. And hairless cats need a TON of grease for protection. Ask any Sphynx owner about the oil spots their cat leaves around the house!",
        "only": [
          "cat"
        ]
      },
      {
        "p": "Shedding plays a crucial role in healthy skin and coat. Hair is constantly being replaced and replenished, and the old stuff has to go somewhere, right?"
      },
      {
        "p": "The exception: hand-strippable breeds. Their primary hair doesn't fall out on its own when it's done. It has to be pulled (hand stripped) so a new hair can grow in its place.",
        "only": [
          "dog",
          "all"
        ]
      },
      {
        "img": "images/c-furpile.webp",
        "alt": "A long-haired cat sitting on the table in a huge pile of undercoat brushed out during the groom",
        "only": [
          "cat"
        ]
      },
      {
        "p": "Some breeds are GREAT shedders, releasing their hair like champs when they're done with it. Others need a lot more help to keep things moving, because not every coat type can release hair on its own."
      },
      {
        "p": "Skin renews its outer layer about every 3 weeks, too. That means every 3 weeks, your {pet} is also trying to get rid of old skin cells."
      },
      {
        "p": "And while we don't necessarily want hair all over our homes (personally, I don't mind, but I get it!), it's important that they shed, and shed well. Growing new hair well is a sign of HEALTHY skin."
      },
      {
        "p": "If shedding stops, that's a sign something is wrong and needs attention. Let us know, and check with your vet."
      }
    ],
    "imageCat": {
      "src": "images/c-shedding.webp",
      "alt": "A tabby cat sniffing a pile of brushed-out fur"
    },
    "imageDog": {
      "src": "images/b-daisy.webp",
      "alt": "Daisy, a golden dog, lying on the grooming table beside a big pile of brushed-out undercoat"
    }
  },
  {
    "title": "Short-haired dogs need baths too",
    "topics": ["bathing"],
    "date": "2026-11-28",
    "tags": [
      "Dog Grooming",
      "Holistic Pet Grooming",
      "Informative"
    ],
    "body": [
      {
        "p": "My heart dog, Sausage (aka Sauce), was an itchy, allergic pup. I bathed him every week to help him stay comfortable. My man."
      },
      {
        "p": "Today I have two short-haired Boston Terrier puppies, and the lesson Sauce taught me still stands: short-haired breeds need frequent bathing MORE, if anything, not less!"
      },
      {
        "p": "{Pets} with less hair rely on oil (sebum) to protect their skin. A thick, dense coat protects the skin very well. A healthy layer of oil works quite well, too. Both need maintenance: one to prevent knots and tangles, the other to prevent build-up of dead skin cells and keep oil production balanced."
      },
      {
        "p": "Skin is a BARRIER, keeping the outside OUT. It's the largest organ in the body, and when it's not healthy, it can really diminish a {pet}'s quality of life."
      },
      {
        "p": "Preventing skin issues takes far less time and money than correcting them, which can be an expensive, difficult and lengthy process. That's why it's not JUST a bath to me. And it's why I use high quality products made to keep skin and hair healthy, not just any store-bought shampoo. It makes ALL THE DIFFERENCE."
      }
    ],
    "image": "images/d-shorthairbath.webp",
    "imageKind": "dog",
    "imageAlt": "A wet short-haired dog standing in the tub mid-bath"
  },
  {
    "title": "Too many baths, or too few?",
    "topics": ["science", "bathing"],
    "date": "2026-11-28",
    "tags": [
      "Dog Grooming",
      "Cat Grooming",
      "Holistic Pet Grooming",
      "Informative"
    ],
    "body": [
      {
        "p": "Grooming will CREATE or PREVENT skin issues. Whether {pets} are groomed often or not at all, grooming practices affect the skin, without a doubt."
      },
      {
        "p": "Skin renews itself about every 3 weeks. In with the new, out with the old! But where does the old go? Some dead skin cells and hair end up in bedding and on floors. A lot of it stays on your {pet} and builds up over time."
      },
      {
        "p": "We want to get to that build-up before they do! Cats don't really groom themselves clean, and we don't want them needing to: all that licking and swallowing leads to hairballs and more.",
        "only": [
          "cat"
        ]
      },
      {
        "p": "The more build-up, the harder it is for the skin to stay balanced: its pH, its oil production, and its bacteria and yeast. All of these make or break skin issues, and they play a HUGE role in environmental allergies."
      },
      {
        "p": "The skin is a barrier, and sebum is its protector. This greasy, waxy oil makes it hard for ANYTHING to reach the skin: environmental irritants, fleas and ticks, bacteria and fungus."
      },
      {
        "list": [
          "Over-bathe with harsh products, and you strip the sebum out. It may look great at first, but over time that crack in the skin's defence system grows, and skin issues get more frequent and more severe.",
          "Don't bathe at all, and you get a different problem: layer after layer of dead skin cells and old oil builds up on the skin, throwing it off balance and weakening its defences from the other direction."
        ]
      },
      {
        "p": "Flaky after a bath? That usually isn't dry skin. Those flakes are dandruff, often a sign the skin is out of balance, like an overgrowth of yeast. Let us know if you notice it, so we can adjust their care."
      },
      {
        "p": "We use high quality products designed to keep skin and coat healthy by supporting balanced oil production and pH. They're gentle enough to use often, and packed with vitamins, minerals and botanicals that feed the skin and coat."
      },
      {
        "p": "Healthy skin and hair are a {pet}'s best defence against their environment. That, and a great groomer!"
      }
    ],
    "imageCat": {
      "src": "images/c-hoodiecat.webp",
      "alt": "A wet cat in a happy hoodie after a bath"
    },
    "imageDog": {
      "src": "images/d-lillybath.webp",
      "alt": "A small wet dog covered in bubbles, licking her nose in the tub"
    }
  },
  {
    "title": "Health first, cute second",
    "topics": ["start", "haircuts"],
    "date": "2026-11-28",
    "tags": [
      "Dog Grooming",
      "Cat Grooming",
      "Holistic Pet Grooming"
    ],
    "body": [
      {
        "p": "\"Professional Pet Stylist\" sounds fancyyyy. But [[I'm a groomer|we're groomers|I'm a groomer]]."
      },
      {
        "p": "[[I focus|We focus|I focus]] on healthy skin and coat, to make sure your {pet} is as comfortable and well protected as possible."
      },
      {
        "p": "We take the long way home, working to make tomorrow's groom better than yesterday's. That means we don't take the quick, easy way out by shaving out matting without need, which damages the coat and keeps the matting coming back."
      },
      {
        "p": "Every coat type, every dog, every cat has their own needs. [[I assess|We assess|I assess]] every {pet} [[I see before I do|we see before we do|I see before I do]] anything. That lets [[me|us|me]] see what they need, and make a plan to meet those needs."
      },
      {
        "p": "Yes, we help turn up the cute, but that's secondary to making sure your {pet} is well. Well!"
      },
      {
        "p": "Does your {pet}'s groomer advocate for their needs? Tell you what happened at each visit? What changes they found or noticed? Whether your {pet} did well, and if anything was uncomfortable for them? [[I hope|We hope|I hope]] so!"
      }
    ],
    "imageCat": {
      "src": "images/c-healthfirst.webp",
      "alt": "A fluffy orange Persian cat wearing round sunglasses"
    },
    "imageDog": {
      "src": "images/d-bowsgroom.webp",
      "alt": "A small fluffy dog with purple bows after a groom"
    }
  },
  {
    "title": "Why we don't recommend lion cuts",
    "topics": ["haircuts"],
    "date": "2026-11-28",
    "tags": [
      "Cat Grooming",
      "Holistic Pet Grooming",
      "Informative"
    ],
    "body": [
      {
        "p": "Lion cuts aren't part of our regular cat care. Removing hair isn't grooming, and groomers care for so much more than hair."
      },
      {
        "p": "A lion cut has no real benefit. The only time we'll remove a cat's coat is as a LAST RESORT, when matting is too tight and severe to comb out. Lion cuts also create the illusion that a cat doesn't need grooming for a long time, so nail and skin care get overlooked."
      },
      {
        "p": "Cats are GREASY. It's normal for them, but it speeds up matting, dandruff and hairballs, and shaving the hair away doesn't help or address any of that."
      },
      {
        "p": "It's really not about the hair. It's about the SKIN, the largest organ in the body, responsible for crucial protection and regulation. Cats are sensitive creatures with paper-thin skin. They need their coat's protection, and they need help maintaining it."
      },
      {
        "h": "\"But my cat LOVES being shaved!\""
      },
      {
        "p": "Some cat parents swear up and down that their cat loves being shaved. We believe them! What we'd bet they love is being free of matting and tangles. Lion cuts are popular because the change is dramatic, easy to see, and \"lasts for months.\" But a bath, or sometimes even one thorough combing session, is enough to keep a cat comfortable without removing their defences."
      },
      {
        "h": "It's about comfort and temperature"
      },
      {
        "p": "Cats are extremely sensitive, with very thin skin. Their coat is insulation, and insulation works both ways: it keeps them warm, and it helps keep them cool. Without it, heat can build up or escape quickly, and a cat has very little control over that beyond moving rooms or finding a warm spot."
      },
      {
        "p": "They need regular baths to remove and REPLACE their oil (we don't want to strip what relies on oil to function), combing and deshedding to prevent matting, shedding and hairballs, plus nail trims and eye and ear cleaning."
      },
      {
        "p": "Full service means FULL SERVICE. We take care of it all."
      }
    ],
    "image": "images/c-lioncut.webp",
    "imageKind": "cat",
    "imageAlt": "A tabby cat beside a pile of combed-out fur instead of a shave"
  },
  {
    "title": "Cats don't hate grooming!",
    "topics": ["visit"],
    "date": "2026-11-28",
    "tags": [
      "Cat Grooming",
      "Informative"
    ],
    "body": [
      {
        "p": "Really! The cats we see are STRUTTING after their grooming sessions."
      },
      {
        "img": "images/cat-crown.webp",
        "alt": "A black cat wearing a little crown after a groom"
      },
      {
        "p": "Cats have a TON of hair, a LOT of oil (sebum), and roughly the same skin cycle we have: about 3 weeks."
      },
      {
        "p": "You likely shower daily, or at least weekly, to get clean and slough off dead skin cells before they build up. Especially if you have greasy hair! And you feel BETTER after getting clean, right? Our cats are the SAME."
      },
      {
        "img": "images/cats-xmas.webp",
        "alt": "Three cats posing for a holiday photo"
      },
      {
        "p": "With routine visits, the session becomes predictable. They know what to expect. No fear, no discomfort, and NOTHING FORCEFUL. Cats like to do their own thing, as I'm sure you know!"
      },
      {
        "img": "images/cat-ipad.webp",
        "alt": "A cat watching a bird video on an iPad on the grooming table"
      },
      {
        "p": "We're all about prevention: helping make sure matting, hairballs, skin issues, ear infections, hair loss and ingrown nails never become a problem in the first place."
      },
      {
        "p": "Let's prevent the discomfort, fear and uncertainty by starting routine grooming right from the start."
      }
    ],
    "image": "images/b-catbath.webp",
    "imageKind": "cat",
    "imageAlt": "A calm ragdoll cat being gently bathed"
  },
  {
    "title": "Puppy coat to adult coat: why we wait",
    "topics": ["matting", "life"],
    "date": "2026-11-28",
    "tags": [
      "Dog Grooming",
      "Informative"
    ],
    "body": [
      {
        "p": "Between about 6 months and 1 year of age, puppies go through a coat change, and it causes a LOT of knots and tangles."
      },
      {
        "p": "Their puppy coat (a single coat) is being pushed out by the adult coat, which, more often than not, is a double coat. That means three different kinds of hair in one {pet} at the same time! There's a lot going on, plus they're going through so many other changes. Until they're fully grown, at about 2 years old, they're a work in progress."
      },
      {
        "p": "Trimming or cutting the coat during this time, because it's messy or doesn't look the way you want, can damage it before it ever has a chance to mature. That can mean a lifetime of more challenging grooming."
      },
      {
        "h": "Why I recommend waiting until 2"
      },
      {
        "p": "If your {pet} is seen every 4 to 6 weeks and doesn't become significantly matted or grow to the floor, they don't need a haircut. And once the adult coat is in and settled, it's often much easier to care for, stays cleaner, and offers better protection."
      },
      {
        "p": "That said, here's what I tell people now (I used to be so rigid, back on my learning curve): if the hair is making you want to pull your hair out, or your {pet}'s, it's worth the risk to trim. The goal is to make grooming easier for everyone, not harder."
      }
    ],
    "image": "images/d-puppyfirst.webp",
    "imageKind": "dog",
    "imageAlt": "A fluffy puppy on its first visit, gently held by the chin on the grooming table"
  },
  {
    "title": "What a haircut does to the top coat",
    "topics": ["science", "haircuts"],
    "date": "2026-11-28",
    "tags": [
      "Dog Grooming",
      "Cat Grooming",
      "Holistic Pet Grooming",
      "Informative"
    ],
    "body": [
      {
        "p": "The primary hair, or top hair, is the main hair. Each hair follicle opening has one, surrounded by a cluster of smaller undercoat (secondary) hairs. The primary hair is the one attached to a tiny muscle (the arrector pili) that lets it stand up."
      },
      {
        "p": "Cats have even more undercoat per follicle than most dogs. Iv San Bernard teaches roughly 12 to 24 secondary hairs for every primary hair.",
        "only": [
          "cat"
        ]
      },
      {
        "p": "Primary hair does a lot of work:"
      },
      {
        "list": [
          "It carries pigment, which helps protect against the sun. [[Dogs rely|Cats rely|Pets rely]] on their coat for much of their UV protection.",
          "It's water repellent.",
          "It doesn't mat or tangle as easily.",
          "It doesn't grab onto dirt and debris.",
          "It reflects light. That's what makes a healthy coat shine."
        ]
      },
      {
        "img": "images/d-shinycoat.webp",
        "alt": "Looking down on a dog's shiny, healthy coat",
        "only": [
          "dog",
          "all"
        ]
      },
      {
        "h": "Cut it anyway? Routinely?"
      },
      {
        "p": "The first time we cut a coat that doesn't need a haircut, we damage the primary hair, maybe a tiny bit, maybe a ton. Cut it super short or super often, and the effects grow more severe. Over time, the primary hair can become so damaged that [[I believe|we believe|I believe]] it dies off."
      },
      {
        "p": "[[I imagine|We imagine|I imagine]] it like grass being choked out by weeds. The weeds here are the undercoat. It's there for support and insulation, and there's more of it than primary hair (sometimes a little more, sometimes A LOT). But it has none of the primary hair's benefits. It's the opposite: soft and fuzzy, and it holds moisture, dirt and debris."
      },
      {
        "p": "All of that increases the risk of skin issues. In our experience, over time, a lack of healthy primary hair can lead to clogged pores, blackheads and pustules. In severe cases, the hair can stop growing back entirely, and the skin thickens. By then, the {pet} is beyond miserable and exhausted, and the toll on the body is high.",
        "only": [
          "dog",
          "all"
        ]
      },
      {
        "p": "Vets even have a name for hair that fails to grow back after clipping: post-clipping alopecia. If your {pet}'s coat isn't growing back, please check with your vet.",
        "only": [
          "dog",
          "all"
        ]
      },
      {
        "p": "Cutting can damage cat hair too, but we don't see it nearly as often as we do in dogs. For cats, the bigger concern is their comfort and their ability to regulate their temperature.",
        "only": [
          "cat"
        ]
      },
      {
        "p": "Shaving a cat takes away their first line of defence and makes it harder for them to regulate their temperature. If your cat's coat isn't growing back after a shave, please check with your vet.",
        "only": [
          "cat"
        ]
      },
      {
        "h": "I can spot it a mile away",
        "only": [
          "dog",
          "all"
        ]
      },
      {
        "p": "I can tell a dog who's getting haircuts they don't need from a mile away. Their ears and tail, where there's usually less undercoat and that are traditionally trimmed less, are vibrant in colour. They show the true quality of the coat, its potential. The body, clipped short? Pale, lacking colour, lacklustre, no shine.",
        "only": [
          "dog",
          "all"
        ]
      },
      {
        "p": "So when I say I spend a lot of time looking at hair... I really do STUDY it.",
        "only": [
          "dog",
          "all"
        ]
      },
      {
        "img": "images/d-topvsunder.webp",
        "alt": "Two piles of dog hair: coarse top coat above, soft white undercoat below",
        "only": [
          "dog",
          "all"
        ]
      }
    ],
    "imageCat": {
      "src": "images/c-topcoat.webp",
      "alt": "A long-haired tabby cat with a full coat, wearing red sunglasses"
    },
    "imageDog": {
      "src": "images/whatahircutdoestotopcoatwhencuttingnotneeded.webp",
      "alt": "Rosie on the grooming table from behind, her clipped body paler than her long, untrimmed tail",
      "full": true
    }
  },
  {
    "title": "Hand stripping isn't just for show dogs",
    "topics": ["haircuts"],
    "date": "2026-11-28",
    "tags": [
      "Dog Grooming",
      "Holistic Pet Grooming",
      "Informative"
    ],
    "body": [
      {
        "p": "I encourage hand-strippable coats to be hand stripped. I often hear, \"He's not a show dog!\" But it's not about looks."
      },
      {
        "p": "This hair needs to be pulled out right from the root to get the signal to grow a new one. Each time a new hair grows in, it's more wiry and harsh in texture, more vibrant in colour, and more water repellent."
      },
      {
        "img": "images/d-handstripbeforeafter.webp",
        "alt": "The same dog before hand stripping (bottom) and after (top)",
        "caption": "Before (bottom) and after (top): coat changes from hand stripping."
      },
      {
        "p": "If I cut that hair instead of pulling it out, it doesn't fall out or shed on its own, so I imagine it kind of dies off. It softens, loses its structure, and eventually disappears. Meanwhile, the undercoat (there's more of it in every follicle, sometimes a lot more) keeps growing, trying to help protect the skin while the coat recovers."
      },
      {
        "p": "So even if we're not aiming for a super harsh show coat, it's still important to pull the hair rather than cut it. That keeps new hair growing and keeps the skin healthy and well protected."
      },
      {
        "p": "This is different from medium-coated or double-coated breeds. They CAN shed on their own, but they still don't tolerate haircuts well."
      }
    ],
    "image": "images/d-cairn2.webp",
    "imageKind": "dog",
    "imageAlt": "A Cairn Terrier with a hand-stripped coat on the grooming table"
  },
  {
    "title": "Worried about your {pet} at the groomer?",
    "topics": ["visit"],
    "date": "2024-02-03",
    "tags": [
      "Cat Grooming",
      "Dog Grooming",
      "Informative"
    ],
    "image": "images/worriedaboutpetatgroomercatpost.webp",
    "imageAlt": "Shauntra face to face with a kitten",
    "body": [
      {
        "p": "That's completely understandable! You're trusting someone with a member of your family, to keep them safe while doing things they may not love, like nail trims or combing."
      },
      {
        "p": "We firmly believe grooming doesn't have to be scary. Sadly, some {pets} have had poor experiences before. If that's happened to yours, we're sorry, and we promise we'll do everything we can to make sure they're in good hands with us."
      },
      {
        "p": "We want you to know:"
      },
      {
        "list": [
          "[[We're pet parents first. Riot and Bruiser (Boston Terrier littermates) are our babies <3|We're pet parents first, and we love our animals just like you love yours <3|We're pet parents first. Riot and Bruiser (Boston Terrier littermates) are our babies <3]]",
          "We're pet CPR certified",
          "We never force your {pet}, and we'll always tell you about any changes, concerns or signs of stress we notice",
          "We keep a clean, comfortable space with well-maintained, up-to-date tools",
          "We're always learning and growing our knowledge. Ellice holds the Iv San Bernard Pet Skin Academy's Skin and Coat Science certification and has completed their Case Study Mentorship, working through real skin and coat cases with one-on-one expert guidance, and keeps building on it every day",
          "Shauntra has been grooming cats for over 15 years. She's our resident cat whisperer: calm, patient, and never forceful. She does our full cat grooms. Shauntra and Ellice both offer cat nail trims, and Ellice also offers eye and ear cleaning",
          "We have a combined 35 years of experience as animal professionals",
          "We're long-time Holland Landing locals. We worked at Holland Landing Animal Hospital from 2014 to 2019, and we still partner with them for sedated grooms",
          "We've been at our current location for over 7 years",
          "We will NEVER give any sedatives or medications. Period.",
          "We see ourselves as advocates and allies for the furry family members we care for"
        ]
      },
      {
        "p": "We often hear \"It's just hair, it's not a big deal.\" We disagree. It is a big deal."
      },
      {
        "p": "Your {pet} isn't \"just a {pet}.\" They're family."
      },
      {
        "img": "images/kittyoncarpet.webp",
        "alt": "A silver tabby cat relaxing on a red patterned rug at home",
        "only": [
          "cat",
          "all"
        ]
      }
    ],
    "imageKind": "any",
    "imageCat": {
      "src": "images/worriedaboutpetatgroomercatpost.webp",
      "alt": "Shauntra face to face with a kitten"
    },
    "imageDog": {
      "src": "images/d-lap.webp",
      "alt": "A grey dog sitting in Ellice's lap while she trims the hair on his paw pads",
      "full": true
    }
  },
  {
    "title": "Cosmetic teeth cleaning for {pets}: is it safe?",
    "topics": ["nails"],
    "date": "2024-02-03",
    "tags": [
      "Dog Grooming",
      "Cat Grooming",
      "Informative"
    ],
    "body": [
      {
        "p": "Shauntra and I (Ellice) both began our careers in veterinary clinics: first at Goldenvale Veterinary Hospital, then at Holland Landing Animal Hospital from 2014 to 2019, before moving to our current location."
      },
      {
        "p": "We asked around to our veterinarian friends, and the general consensus is, unfortunately, no. Cosmetic teeth cleaning for {pets} isn't necessarily safe, or effective."
      },
      {
        "h": "Why it's so appealing"
      },
      {
        "list": [
          "You want to care for their teeth, freshen their breath and prevent pain",
          "No general anesthetic or sedation",
          "A much lower cost than a dental cleaning at the vet (there's a reason!)",
          "No extractions"
        ]
      },
      {
        "h": "What are the risks?"
      },
      {
        "list": [
          "It goes in blind. Without dental x-rays to see below the gum line, there's no way to know the teeth are healthy enough to withstand cleaning.",
          "Scaling and scraping around inflamed gums and broken or rotting teeth on a {pet} who isn't sedated can lead to injury if they move, causing more pain and discomfort.",
          "Without intubation, {pets} are more likely to inhale plaque and tartar, increasing the risk of pneumonia.",
          "Without sedation, or knowing what's happening at the roots, a thorough and safe cleaning is near impossible. Plaque and tartar left behind after an aggravating cleaning can increase the risk of infection and complications."
        ]
      },
      {
        "h": "Vet dentals aren't cheap... so what can I do?"
      },
      {
        "p": "The best prevention is daily brushing. Start your {pets} young if you can, and use a pet-safe, enzymatic toothpaste. There are lots of toothbrush styles to try, and many products to help keep your {pet}'s teeth healthy."
      },
      {
        "p": "If your {pet}'s breath is truly horrendous, chances are they have broken or rotting teeth and would benefit immensely from a dental cleaning. February is Dental Health Month, and many veterinary clinics offer a discount on dental cleanings. Ask your vet if theirs does!"
      },
      {
        "p": "Many pet parents worry about the risks of sedation or anesthetic, which is completely understandable. You love your {pets} like family, and so do we! Our Boston Terrier, Orka, had a small, crowded mouth, and by 9 years old she'd already had her first dental cleaning.",
        "only": [
          "dog",
          "all"
        ]
      },
      {
        "p": "Many {pets} seem more youthful, playful and happy after a dental cleaning. It's a routine, safe procedure that, when needed, brings immense relief and can add years to their life."
      },
      {
        "p": "Small breeds are especially prone to dental issues and often need more frequent, consistent care to prevent the need for dental cleanings. Broken and damaged teeth and inflamed gums can cause great pain and contribute to other health problems over time. Unfortunately, cosmetic teeth cleaning isn't a safe or effective solution.",
        "only": [
          "dog",
          "all"
        ]
      },
      {
        "p": "Dental disease is very common in cats, too, and cats are experts at hiding mouth pain. Unfortunately, cosmetic teeth cleaning isn't a safe or effective solution for them either.",
        "only": [
          "cat"
        ]
      }
    ],
    "imageCat": {
      "src": "images/c-teeth.webp",
      "alt": "A black cat peeking out of a carrier"
    },
    "imageDog": {
      "src": "images/d-toybucket.webp",
      "alt": "A fluffy puppy chomping on a white toy bone in the toy bucket"
    }
  },
  {
    "title": "Is professional grooming worth it for cats?",
    "topics": ["visit"],
    "date": "2024-02-03",
    "tags": [
      "Cat Grooming",
      "Holistic Pet Grooming",
      "Informative"
    ],
    "image": "images/b-cathairrr.webp",
    "imageAlt": "A fluffy cat beside a big pile of brushed-out fur",
    "body": [
      {
        "p": "Yes! Cats have a lot of hair and natural oil, and their skin renews about every 3 weeks. Licking doesn't remove that build-up, and swallowing it can lead to hairballs, constipation and, in some cases, blockages. Hairless cats need especially frequent baths."
      },
      {
        "h": "Can I do it at home?"
      },
      {
        "p": "Absolutely, if you comb often, there's no matting, and nails are cared for. But every cat benefits from a regular bath-and-groom schedule."
      },
      {
        "h": "What do groomers do differently?"
      },
      {
        "p": "No secrets here. Practice and experience make us thorough and efficient, and we use high quality products, tools and equipment for the best results."
      },
      {
        "h": "Indoor cats too?"
      },
      {
        "p": "Yes! Indoor cats shed skin and hair all year. Regular grooming helps prevent hairballs, matting and heavy shedding."
      }
    ],
    "imageKind": "cat"
  },
  {
    "title": "Photo gallery",
    "date": "2024-01-01",
    "tags": [
      "Dog Grooming",
      "Cat Grooming"
    ],
    "keywords": "photos pictures gallery",
    "image": "images/c-worried.webp",
    "body": [
      {
        "p": "Some of our favourite moments from the salon. Tap a photo to see it bigger."
      },
      {
        "gallery": [
          {
            "src": "images/cutedogpostgroominbowtie.webp",
            "alt": "A fluffy white dog in a blue bow tie after a groom",
            "only": [
              "dog",
              "all"
            ]
          },
          {
            "src": "images/stormyglasses.webp",
            "alt": "A fluffy dog in sunglasses posing in front of flowers",
            "only": [
              "dog",
              "all"
            ]
          },
          {
            "src": "images/shauntrawithdogrestingontablepostgroom.webp",
            "alt": "Shauntra with a black dog resting on the grooming table after a groom",
            "only": [
              "dog",
              "all"
            ]
          },
          {
            "src": "images/cutepuppostgroom.webp",
            "alt": "A red poodle in a Crzy4k9s & Cats 2 bandana after a groom",
            "only": [
              "dog",
              "all"
            ]
          },
          {
            "src": "images/doglayingdownbeingdried.webp",
            "alt": "A senior dog resting on a towel while being dried",
            "only": [
              "dog",
              "all"
            ]
          },
          {
            "src": "images/dogsleepingongroomingtable.webp",
            "alt": "A golden retriever resting its head on the grooming table",
            "only": [
              "dog",
              "all"
            ]
          },
          {
            "src": "images/sideviewofpuppycutehairineye.webp",
            "alt": "A puppy with hair in its eye, side view",
            "only": [
              "dog",
              "all"
            ]
          },
          {
            "src": "images/tickonarmpitofdogfoundduringdrying.webp",
            "alt": "A tick found in a dog's armpit during drying",
            "only": [
              "dog",
              "all"
            ]
          },
          {
            "src": "images/moreringsonwhitenailfromfungus.webp",
            "alt": "Rings left behind on a white dog nail",
            "only": [
              "dog",
              "all"
            ]
          },
          {
            "src": "images/catintheircarrierlookslikeastronaut.webp",
            "alt": "A fluffy cat in a bubble carrier, looking like an astronaut",
            "only": [
              "cat",
              "all"
            ]
          },
          {
            "src": "images/wecatwrappedup.webp",
            "alt": "A wet cat wrapped snugly in a towel after a bath",
            "only": [
              "cat",
              "all"
            ]
          },
          {
            "src": "images/catonpurpledresser.webp",
            "alt": "A long-haired cat relaxing in the salon",
            "only": [
              "cat",
              "all"
            ]
          },
          {
            "src": "images/d-purple-bow.webp",
            "alt": "A dark curly dog in a sparkly purple bow after a groom",
            "only": [
              "dog",
              "all"
            ]
          },
          {
            "src": "images/d-red-bow.webp",
            "alt": "A cream curly dog in a red bow after a groom",
            "only": [
              "dog",
              "all"
            ]
          },
          {
            "src": "images/d-holiday-bowtie.webp",
            "alt": "A long-coated sable dog in a Merry Christmas bow tie, with Ellice's hand resting on the coat",
            "only": [
              "dog",
              "all"
            ]
          },
          {
            "src": "images/c-grammy-santa.webp",
            "alt": "Grammy, a grey long-haired cat, posing in a striped bow beside Santa",
            "only": [
              "cat",
              "all"
            ]
          },
          {
            "src": "images/c-shauntra-grammy-photoshoot.webp",
            "alt": "Shauntra settling Grammy in for her holiday photos",
            "only": [
              "cat",
              "all"
            ]
          },
          {
            "src": "images/d-golden-bone-table.webp",
            "alt": "A golden retriever sitting calmly on the grooming table, holding a toy bone",
            "only": [
              "dog",
              "all"
            ]
          },
          {
            "src": "images/d-shiba-bandana.webp",
            "alt": "A Shiba Inu in a purple bandana after a groom",
            "only": [
              "dog",
              "all"
            ]
          },
          {
            "src": "images/d-kennel-toy.webp",
            "alt": "A brindle dog resting on a cushion with a plush toy, waiting for pick-up",
            "only": [
              "dog",
              "all"
            ]
          },
          {
            "src": "images/c-purpledresser-persian.webp",
            "alt": "A long-haired Persian cat in a purple collar on our purple dresser",
            "only": [
              "cat",
              "all"
            ]
          },
          {
            "src": "images/c-bathhands.webp",
            "alt": "A wet ragdoll-type cat being gently held during the bath",
            "only": [
              "cat",
              "all"
            ]
          },
          {
            "src": "images/c-furpile.webp",
            "alt": "A long-haired cat sitting on the table in a huge pile of undercoat brushed out during the groom",
            "only": [
              "cat",
              "all"
            ]
          },
          {
            "src": "images/tripleoilbottle.webp",
            "alt": "A bottle of our triple oil"
          }
        ]
      }
    ],
    "imageAlt": "A fluffy cat relaxing above a Boston Terrier napping among toys",
    "imageKind": "any"
  }
];

// The topic shelves on the Skin and Coat School front page (Ellice OK'd the names, Dec 19).
// A post goes on a shelf with "topics": ["key", ...]. A post can sit on more than one shelf.
// The photo gallery has no topics: it has its own button at the bottom.
const TOPICS = [
  { key: "start", name: "Start here", about: "Who we are, how we work, and why we groom the way we do." },
  { key: "science", name: "Skin and coat science", about: "How skin and hair work, and what grooming does to them." },
  { key: "haircuts", name: "Haircuts and shaving", about: "Does your {pet} need a haircut? What cutting and shaving do to the coat." },
  { key: "matting", name: "Matting and combing", about: "Why mats form close to the skin, combing versus shaving, and shedding." },
  { key: "bathing", name: "Bathing, drying and spa", about: "How often to bathe, bath order, drying, and hydro-ozone." },
  { key: "nails", name: "Nails, ears, eyes and teeth", about: "Long nails, hair near the eyes, nail beds, teeth and hidden pain." },
  { key: "itchy", name: "Itchy skin and pests", about: "Allergies, itchy feet, skin changes, fleas and ticks." },
  { key: "products", name: "Products we use", about: "What we put on your {pet}'s skin and coat, and why." },
  { key: "life", name: "Puppies, kittens and seniors", about: "Coat changes as they grow, and care as they age." },
  { key: "visit", name: "Your visit", about: "What to expect, how often to come, and how we keep your {pet} comfortable." },
];

// "What's going on with your {pet}?" on the Skin and Coat School front page (Ellice picked this layout, Dec 21):
// tiles in everyday words for what pet parents notice at home. Tapping one opens a short helper page:
// intro, "the short version", an optional "your vet first if" box, then the posts below (exact titles, in order).
// Each tile's icon is WORRY_ICONS[key] in app.js. also: other worry keys to suggest. {pet} words work here too.
// A tile hides on DOGS or CATS when none of its posts are for that side. We never diagnose: health goes to the vet.
const WORRIES = [
  {
    key: "itchy", name: "Itchy or scratching", hint: "Licking paws, chewing, rubbing",
    intro: "An itchy {pet} is an uncomfortable {pet}, and it's hard to watch. Here's what we know, and where grooming fits in.",
    short: "Itch has many possible causes, and only your vet can tell you which one it is. What grooming can do is look after the skin: gentle products, a full rinse and a thorough dry. At every visit we look at the skin and tell you what we noticed.",
    vet: "the scratching keeps them up, you see open sores, bald patches or redness, or it's getting worse. We're happy to work with your vet's plan.",
    posts: ["Itchy feet and orange-brown nail beds", "Seasonal allergies vs. food allergies", "Skin changes we watch for", "Hydration spray", "What we do if we find a lump, bump or sore", "Dandruff and flaky skin", "Winter paws and summer sap"],
    also: ["pests", "coat"],
  },
  {
    key: "mats", name: "Knots and mats", hint: "Clumps, tangles, felted spots",
    intro: "Mats can build up quietly, even on a {pet} who gets brushed at home.",
    short: "Mats start close to the skin, where they're hard to see, and they pull on the skin as they tighten. Coat length isn't the cause. Combing all the way to the skin between visits, and regular visits, stop them from forming.",
    vet: "the skin under a mat looks red, wet or sore.",
    posts: ["I found a mat. What now?", "Matting isn't a length problem", "Combing over shaving, all day", "Why your {pet}'s hair matters", "Doodles and curly coats: why they mat so fast", "Burrs, sticks and grass seeds", "Which brush should I buy?", "Should my {pet} be groomed in winter?"],
    also: ["shedding", "haircut"],
  },
  {
    key: "shedding", name: "Hair everywhere", hint: "Shedding, blowing coat",
    intro: "Hair on the couch, the floor and your clothes? You're not alone.",
    short: "Shedding is how a healthy coat renews itself, so the goal isn't to stop it. Taking out the loose undercoat during the bath and dry means less of it lands in your home, and less of it turns into mats.",
    vet: "you see thin or bald patches, or the shedding suddenly changes a lot.",
    posts: ["How do you stop shedding? You don't want to!", "Combing over shaving, all day", "Hydro-ozone therapy: why we love it", "Hairballs and grooming", "Which brush should I buy?"],
    also: ["mats", "haircut"],
  },
  {
    key: "pests", name: "Fleas or ticks", hint: "Found one? Start here",
    intro: "Finding a flea or a tick is upsetting. Here's what helps.",
    short: "Fleas and ticks are a job for your vet's prevention plan. A bath washes some fleas off the coat, but most of a flea problem lives in the home, not on the pet. Ticks are around in Ontario even in winter.",
    vet: "for a prevention plan, and right away if you find a tick attached or your {pet} seems unwell.",
    posts: ["How to remove a tick from your {pet}", "Fleas: why a flea bath isn't enough", "Ticks don't take winter off"],
    also: ["itchy"],
  },
  {
    key: "coat", name: "Smelly, greasy or dry", hint: "Coat feels off between visits",
    intro: "When the coat feels or smells off, the skin underneath is usually telling us something.",
    short: "Skin makes its own natural oil to protect itself. Bathing too often, bathing too little, or harsh products can all upset that balance. The right routine depends on your {pet}'s skin and coat, so we'll talk it through with you.",
    vet: "the smell comes from the ears, the mouth or one spot on the skin, or the skin looks flaky, red or sore.",
    posts: ["Too many baths, or too few?", "Short-haired dogs need baths too", "Triple oil, a.k.a. \"Liquid gold\"", "Hydration spray", "Bathing your {pet} at home between visits", "Hairless cats aren't easier", "Why does my {pet} smell bad soon after a groom?", "Do cats need baths?", "My dog rolled in something gross", "Dandruff and flaky skin", "Why we don't express anal glands", "Hydro ozone and skin therapy: helping skin restore itself"],
    also: ["often", "itchy"],
  },
  {
    key: "nails", name: "Long nails", hint: "Clicking on the floor, snagging",
    intro: "Hear clicking on the floor? That's a sign the nails are getting long.",
    short: "Long nails change how a {pet} stands and walks, and that can hurt. Regular trims keep them comfortable. Nails that are hard to keep short usually need trims more often, not bigger trims.",
    vet: "a nail is broken or bleeding, or a toe looks swollen.",
    posts: ["Can I trim my {pet}'s nails at home?", "Long nails hurt", "Dewclaws and curled nails", "Itchy feet and orange-brown nail beds", "\"But they seem fine\": how {pets} hide pain", "Winter paws and summer sap"],
    also: ["older"],
  },
  {
    key: "haircut", name: "Haircut or shave?", hint: "Hot weather, lion cuts, length",
    intro: "Thinking a shorter coat would be easier, or cooler? Here's what happens to the coat first.",
    short: "Most {pets} don't need a haircut to be comfortable. The coat protects the skin from sun, heat and cold, and shaving can change how it grows back. We'll always tell you honestly whether a cut will help.",
    posts: ["[[Most dogs don't need haircuts|Cats don't need haircuts!|Most pets don't need haircuts]]", "What a haircut does to the top coat", "Why we don't recommend lion cuts", "Health first, cute second", "Hand stripping isn't just for show dogs", "How to help an overheating {pet}: know the signs", "Doodles and curly coats: why they mat so fast", "Should my {pet} be groomed in winter?"],
    also: ["mats", "shedding"],
  },
  {
    key: "nervous", name: "Nervous or first groom", hint: "Worried how they'll do",
    intro: "It's normal to worry. We groom one-on-one and go at your {pet}'s pace.",
    short: "We take breaks when a pet needs them, and we stop if they're too stressed. You'll always hear how it went.",
    posts: ["Worried about your {pet} at the groomer?", "Cats don't hate grooming!", "When a cat pants, we stop", "Our philosophy: do no harm, pets are family", "Can you sedate my {pet}?", "What happens at a visit, step by step", "How do I get my cat into the carrier without a fight?", "How to choose a groomer for your {pet}", "Is this normal after grooming?"],
    also: ["young", "older"],
  },
  {
    key: "face", name: "Eyes, ears or teeth", hint: "Hair in eyes, ears, breath",
    intro: "Faces need gentle hands. Here's what we look after, and what goes to your vet.",
    short: "We keep hair away from the eyes and look at the ears at every visit, and we tell you if something looks different. Teeth, breath and anything that looks sore are for your vet.",
    vet: "eyes are red, squinting or weepy, ears smell or seem sore, or breath changes.",
    posts: ["Your {pet}'s eyes: when to see the vet first", "Ears: what we check, and when to see the vet", "Hair in the eyes? Not on our watch", "Cosmetic teeth cleaning for {pets}: is it safe?", "\"But they seem fine\": how {pets} hide pain", "Tear stains", "Why we don't brush teeth"],
    also: ["older"],
  },
  {
    key: "young", name: "New puppy or kitten", hint: "When to start, what to expect",
    intro: "Congratulations! Early visits help set up a lifetime of calm grooming.",
    short: "Short, gentle visits while they're young help them learn that grooming is calm and safe. Their coat also changes as they grow, so what they need changes too.",
    posts: ["Puppies & Kittens 2: why we start early", "Puppy coat to adult coat: why we wait", "Worried about your {pet} at the groomer?", "Cats don't hate grooming!", "When to check with your vet before a groom", "Are any dogs hypoallergenic?"],
    also: ["nervous", "often"],
  },
  {
    key: "older", name: "Getting older", hint: "Stiff, slower, hiding discomfort",
    intro: "Older {pets} deserve extra patience, and they get it here.",
    short: "Older {pets} often hide discomfort. We go slower, give more breaks, and tell you what we notice so you can check it with your vet.",
    vet: "you notice new lumps, stiffness, or changes in how they eat, move or act.",
    posts: ["\"But they seem fine\": how {pets} hide pain", "Long nails hurt", "Skin changes we watch for", "What we do if we find a lump, bump or sore", "When to check with your vet before a groom", "My older cat has a greasy, matted back", "Dewclaws and curled nails"],
    also: ["nails", "nervous"],
  },
  {
    key: "skunk", name: "Skunked!", hint: "Skunk SOS: what to do tonight",
    intro: "Sprayed by a skunk? Take a breath. Here's what to do at home.",
    short: "If we can smell skunk when a pet arrives, we have to decline the visit, out of consideration for the tenants who live above us. The post below has a home remedy and step-by-step tips.",
    vet: "your {pet} was sprayed in the eyes or mouth, was sprayed heavily, or was bitten or scratched by the skunk.",
    posts: ["Skunk SOS: what to do when your {pet} gets sprayed", "My dog rolled in something gross"],
    also: ["coat"],
  },
  {
    key: "often", name: "How often to groom", hint: "Every 4, 5, 6 weeks or more?",
    intro: "There's no one answer, but there is a right answer for your {pet}.",
    short: "It depends on the coat, the skin and your routine at home. Regular visits are about keeping skin and coat healthy, not only a tidy look.",
    posts: ["How often should my {pet} be groomed?", "\"If you're not cutting the hair, what am I paying for?\"", "Is professional grooming worth it for cats?", "Too many baths, or too few?", "Hairless cats aren't easier", "Doodles and curly coats: why they mat so fast", "Should my {pet} be groomed in winter?"],
    also: ["coat", "mats"],
  },
];
