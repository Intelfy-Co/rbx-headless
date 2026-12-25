// The order in which overlap queries list parts, as measured in Studio. Parts stand in
// a tree of cells: blocks of 256 studs along x, then y, then z, each split in eight, down
// to 8 studs. A part is in every cell it touches, on the finest level where those are few.
// A cell comes before the smaller ones in it and lists its loose parts, then the fixed
// ones, each as they came; the last fills the place of one that leaves.
use glam::{Mat3, Vec3};
use std::cmp::Reverse;
use std::collections::{BTreeMap, HashMap, HashSet};

const SMALLEST: f32 = 8.;
const LEVELS: u8 = 5;
type Cell = (u8, [i32; 3]);

#[derive(Clone, Copy, PartialEq)]
struct Place {
    level: u8,
    low: [i32; 3],
    high: [i32; 3],
    fixed: bool,
}
impl Place {
    fn cells(&self) -> impl Iterator<Item = Cell> + use<> {
        let Place {
            level, low, high, ..
        } = *self;
        (low[0]..=high[0]).flat_map(move |x| {
            (low[1]..=high[1])
                .flat_map(move |y| (low[2]..=high[2]).map(move |z| (level, [x, y, z])))
        })
    }
    fn holds(&self, c: &Cell) -> bool {
        self.level == c.0 && (0..3).all(|i| (self.low[i]..=self.high[i]).contains(&c.1[i]))
    }
}

#[derive(Default)]
pub(crate) struct Order {
    places: HashMap<u32, Place>,
    cells: HashMap<Cell, [Vec<u32>; 2]>,
    // New parts, which enter at the next query or step.
    fresh: Vec<(u32, Place)>,
}
impl Order {
    // Notes where a part is; one too far out has no cell.
    pub(crate) fn place(&mut self, id: u32, at: Vec3, turn: Mat3, size: Vec3, fixed: bool) {
        let half = turn.abs() * (size / 2. + 0.3);
        if !((at.abs() + half).max_element() < 1e8) {
            return self.remove(id);
        }
        let mut level = 0;
        let mut cell = SMALLEST;
        while level < LEVELS && ((half * 2. + 16.) / cell).element_product() > 100. {
            level += 1;
            cell *= 2.;
        }
        let new = Place {
            level,
            low: ((at - half) / cell).floor().as_ivec3().to_array(),
            high: ((at + half) / cell).floor().as_ivec3().to_array(),
            fixed,
        };
        // Only a part larger than the coarsest cells can be in very many.
        if (0..3).any(|i| new.high[i] - new.low[i] > 64) {
            return self.remove(id);
        }
        match self.places.get(&id).copied() {
            None => {
                if let Some(f) = self.fresh.iter_mut().rev().find(|f| f.0 == id) {
                    f.1 = new;
                } else {
                    self.fresh.push((id, new));
                }
            }
            Some(old) if old == new => {}
            Some(old) => {
                let stays = old.fixed == new.fixed;
                for c in old.cells() {
                    if !(stays && new.holds(&c)) {
                        self.leave(id, c, old.fixed);
                    }
                }
                for c in new.cells() {
                    if !(stays && old.holds(&c)) {
                        self.cells.entry(c).or_default()[fixed as usize].push(id);
                    }
                }
                self.places.insert(id, new);
            }
        }
    }
    fn leave(&mut self, id: u32, c: Cell, fixed: bool) {
        if let Some(lists) = self.cells.get_mut(&c) {
            let list = &mut lists[fixed as usize];
            if let Some(i) = list.iter().position(|&o| o == id) {
                list.swap_remove(i);
            }
            if lists.iter().all(Vec::is_empty) {
                self.cells.remove(&c);
            }
        }
    }
    pub(crate) fn remove(&mut self, id: u32) {
        if let Some(old) = self.places.remove(&id) {
            for c in old.cells() {
                self.leave(id, c, old.fixed);
            }
        } else if let Some(i) = self.fresh.iter().position(|f| f.0 == id) {
            self.fresh.swap_remove(i);
        }
    }
    // Lets the new parts in, in the order of `list` where one is given.
    pub(crate) fn settle(&mut self, list: Option<Vec<u32>>) {
        if let Some(list) = list {
            let at: HashMap<u32, usize> = list.into_iter().zip(1..).collect();
            self.fresh.sort_by_key(|f| at.get(&f.0).copied());
        }
        for (id, place) in std::mem::take(&mut self.fresh) {
            for c in place.cells() {
                self.cells.entry(c).or_default()[place.fixed as usize].push(id);
            }
            self.places.insert(id, place);
        }
    }
    // Sorts what a query between these corners found. Parts not in cells come last.
    pub(crate) fn sort(&mut self, ids: &mut Vec<u32>, low: Vec3, high: Vec3) {
        self.settle(None);
        if ids.len() < 2 {
            return;
        }
        type Key = ([i32; 3], u32, Reverse<u8>, bool);
        let mut groups: BTreeMap<Key, (Cell, HashSet<u32>)> = BTreeMap::new();
        let mut rest = vec![];
        for &id in ids.iter() {
            let Some(p) = self.places.get(&id) else {
                rest.push(id);
                continue;
            };
            // The first cell the query comes to of those the part is in.
            let cell = SMALLEST * (1 << p.level) as f32;
            let from = ((low / cell).ceil() - 1.).as_ivec3().to_array();
            let to = (high / cell).floor().as_ivec3().to_array();
            let at: [i32; 3] = std::array::from_fn(|i| {
                p.low[i]
                    .max(from[i])
                    .min(p.high[i])
                    .min(to[i].max(p.low[i]))
            });
            let whole = 1 << (LEVELS - p.level);
            let block = at.map(|v| v.div_euclid(whole));
            let mut path = 0;
            for bit in 0..LEVELS as u32 {
                for i in 0..3 {
                    let v = (at[i].rem_euclid(whole) << p.level) as u32;
                    path |= (v >> bit & 1) << (bit * 3 + i as u32);
                }
            }
            (groups.entry((block, path, Reverse(p.level), p.fixed)))
                .or_insert_with(|| ((p.level, at), HashSet::new()))
                .1
                .insert(id);
        }
        ids.clear();
        for ((.., fixed), (cell, wanted)) in groups {
            let list = self.cells.get(&cell).map(|l| &l[fixed as usize]);
            ids.extend(list.into_iter().flatten().filter(|id| wanted.contains(id)));
        }
        rest.sort_unstable();
        ids.extend(rest);
    }
}
