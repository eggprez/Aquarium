//! The hole a player card shows through.
//!
//! The video sits above the page, so a card opened from a pill in the player
//! bar can only be seen where there is no video. The page says where its card
//! is (`player_set_card_hole`) and the picture is left out of exactly that
//! rounded rectangle; the rest of it plays on around the card.
use serde::Deserialize;

/// A rounded rectangle in logical px from the video's top-left corner, which
/// is also the page's.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Deserialize)]
pub struct Hole {
    pub x: i32,
    pub y: i32,
    pub w: i32,
    pub h: i32,
    #[serde(default)]
    pub radius: i32,
}

/// `(x, y, w, h)`, top-left origin.
pub type Rect = (i32, i32, i32, i32);

impl Hole {
    /// The part inside a video of `w`×`h` logical px, or `None` if they don't
    /// meet.
    pub fn within(self, w: i32, h: i32) -> Option<Hole> {
        let (x0, y0) = (self.x.max(0), self.y.max(0));
        let x1 = self.x.saturating_add(self.w).min(w);
        let y1 = self.y.saturating_add(self.h).min(h);
        if x1 <= x0 || y1 <= y0 {
            return None;
        }
        Some(Hole { x: x0, y: y0, w: x1 - x0, h: y1 - y0, radius: self.radius })
    }

    /// The bounding rectangle, corners included.
    pub fn bounds(&self) -> Rect {
        (self.x, self.y, self.w, self.h)
    }

    /// The shape as rectangles in physical px, for clearing with a scissor:
    /// one for the straight middle, and one per run of equally inset rows in
    /// the rounded corners.
    pub fn rects(&self, scale: i32) -> Vec<Rect> {
        let s = scale.max(1);
        let (x, y, w, h) = (self.x * s, self.y * s, self.w * s, self.h * s);
        if w <= 0 || h <= 0 {
            return Vec::new();
        }
        let r = (self.radius.max(0) * s).min(w / 2).min(h / 2);
        let inset = |row: i32| {
            let up = r as f64 - row as f64 - 0.5;
            (r as f64 - ((r * r) as f64 - up * up).max(0.0).sqrt()).round() as i32
        };
        let mut out = Vec::new();
        let mut row = 0;
        while row < r {
            let i = inset(row);
            let mut end = row + 1;
            while end < r && inset(end) == i {
                end += 1;
            }
            let tall = end - row;
            if w > 2 * i {
                out.push((x + i, y + row, w - 2 * i, tall));
                out.push((x + i, y + h - end, w - 2 * i, tall));
            }
            row = end;
        }
        if h > 2 * r {
            out.push((x, y + r, w, h - 2 * r));
        }
        out
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn hole(x: i32, y: i32, w: i32, h: i32, radius: i32) -> Hole {
        Hole { x, y, w, h, radius }
    }

    /// Which pixels of a `w`×`h` picture the rectangles take, checking that no
    /// pixel is taken twice.
    fn mask(rects: &[Rect], w: i32, h: i32) -> Vec<Vec<bool>> {
        let mut m = vec![vec![false; w as usize]; h as usize];
        for &(x, y, rw, rh) in rects {
            for row in y..y + rh {
                for col in x..x + rw {
                    let px = &mut m[row as usize][col as usize];
                    assert!(!*px, "({col},{row}) taken twice");
                    *px = true;
                }
            }
        }
        m
    }

    #[test]
    fn a_square_hole_is_one_rectangle_in_physical_px() {
        assert_eq!(hole(10, 20, 30, 40, 0).rects(2), vec![(20, 40, 60, 80)]);
        assert_eq!(hole(10, 20, 30, 40, 0).rects(0), vec![(10, 20, 30, 40)], "a scale below 1 is 1");
        assert!(hole(0, 0, 0, 40, 5).rects(1).is_empty());
    }

    /// Only the card's own shape is taken off the picture: everything beside
    /// it, and the picture outside its rounded corners, stays.
    #[test]
    fn a_rounded_hole_leaves_its_corners_and_everything_around_it() {
        let m = mask(&hole(4, 3, 40, 30, 10).rects(2), 100, 80);
        let (x0, y0, x1, y1) = (8, 6, 88, 66);
        for (row, cols) in m.iter().enumerate() {
            for (col, &taken) in cols.iter().enumerate() {
                let inside = col >= x0 && col < x1 && row >= y0 && row < y1;
                assert!(inside || !taken, "({col},{row}) is outside the card");
            }
        }
        for (cx, cy) in [(x0, y0), (x1 - 1, y0), (x0, y1 - 1), (x1 - 1, y1 - 1)] {
            assert!(!m[cy][cx], "corner ({cx},{cy}) should keep its picture");
        }
        // The middle of each edge, and the centre, are the card's.
        for (cx, cy) in [(48, y0), (48, y1 - 1), (x0, 36), (x1 - 1, 36), (48, 36)] {
            assert!(m[cy][cx], "({cx},{cy}) should show the card");
        }
        // The same shape top and bottom, left and right.
        for row in y0..y1 {
            assert_eq!(m[row], m[y0 + y1 - 1 - row], "row {row}");
            let line = &m[row][x0..x1];
            assert!(line.iter().eq(line.iter().rev()), "row {row} is lopsided");
        }
    }

    #[test]
    fn a_radius_too_big_for_the_card_is_cut_down() {
        let m = mask(&hole(0, 0, 10, 10, 500).rects(1), 10, 10);
        assert!(!m[0][0] && m[5][5] && m[0][5]);
        assert_eq!(hole(0, 0, 10, 10, -3).rects(1), vec![(0, 0, 10, 10)]);
    }

    #[test]
    fn a_hole_is_kept_inside_the_picture() {
        assert_eq!(hole(10, 10, 20, 20, 4).within(100, 100), Some(hole(10, 10, 20, 20, 4)));
        assert_eq!(hole(-5, 90, 20, 40, 4).within(100, 100), Some(hole(0, 90, 15, 10, 4)));
        assert_eq!(hole(100, 0, 20, 20, 4).within(100, 100), None);
        assert_eq!(hole(0, 0, 0, 0, 0).within(100, 100), None);
        assert_eq!(hole(1, 1, i32::MAX, i32::MAX, 0).within(100, 100), Some(hole(1, 1, 99, 99, 0)));
    }

    #[test]
    fn the_page_sends_plain_numbers_and_may_leave_the_radius_out() {
        let h: Hole = serde_json::from_str(r#"{"x":1,"y":2,"w":3,"h":4,"radius":5}"#).unwrap();
        assert_eq!(h, hole(1, 2, 3, 4, 5));
        let h: Hole = serde_json::from_str(r#"{"x":1,"y":2,"w":3,"h":4}"#).unwrap();
        assert_eq!(h.radius, 0);
        assert_eq!(h.bounds(), (1, 2, 3, 4));
    }
}
